import AVFoundation
import CoreImage
import KomaCore
import Observation
import UIKit

struct LensOption: Identifiable, Hashable, Sendable {
    let id: String
    let focalLength35mm: Int
    let displayLabel: String
    let zoomFactor: CGFloat
    let aperture: Double
}

enum ManualControlParameter: String, CaseIterable, Identifiable, Sendable {
    case ev = "EV", iso = "ISO", shutter = "SS", whiteBalance = "WB", focus = "MF"
    var id: String { rawValue }
}

enum FlashPreference: String, CaseIterable, Sendable {
    case off, auto, on
}

enum CameraAuthorizationState: Equatable, Sendable {
    case notDetermined, authorized, denied, restricted, unavailable
}

struct CapturedPhotoPayload: Sendable {
    let originalData: Data
    let displayCGImage: CGImage
    let metadata: PhotoMetadata
    let recipe: FilmRecipe?
}

private enum CameraError: LocalizedError {
    case unavailable, unsupportedControl, unsupportedFormat, processingFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: "相机不可用。"
        case .unsupportedControl: "当前镜头不支持此调节。"
        case .unsupportedFormat: "当前镜头或变焦倍率不支持此拍摄格式。"
        case .processingFailed: "无法处理拍摄的照片。"
        }
    }
}

@MainActor @Observable
final class CameraEngine {
    var authorizationState: CameraAuthorizationState = .notDetermined
    var isRunning = false
    var isCapturing = false
    var isInterrupted = false
    var interruptionReason: String?
    var isUsingFrontCamera = false
    var availableLenses: [LensOption] = []
    var selectedLensID = "24"
    var currentZoomFactor: CGFloat = 1
    var activeFocalLength35mm = 24
    var format: CaptureFormat = .heif
    var supportedFormats: [CaptureFormat] = [.heif]
    var aspectRatio: AspectRatio = .fourThree {
        didSet { updatePreview() }
    }
    var captureOrientation: CaptureOrientation = .portrait {
        didSet {
            let orientation = captureOrientation
            bridge.sessionQueue.async { [bridge] in
                bridge.updateOrientation(orientation)
            }
        }
    }
    var flashMode: FlashPreference = .off
    var timerSeconds = 0
    var countdownRemaining = 0
    var activeRecipe: FilmRecipe {
        didSet {
            updatePreview()
            if !isUpdatingRecipeFromHardware, activeRecipe.id != oldValue.id {
                let id = activeRecipe.id
                bridge.sessionQueue.async { [bridge] in bridge.selectRecipe(id) }
            }
        }
    }
    var onRecipeSelectedFromHardware: ((FilmRecipe) -> Void)?
    var onPhotoCaptured: ((CapturedPhotoPayload) -> Void)?
    var lastErrorMessage: String?

    var liveISO: Float = 100
    var minISO: Float = 50
    var maxISO: Float = 3200
    var isManualISO = false
    var liveShutterSeconds = 1.0 / 125.0
    var minShutterSeconds = 1.0 / 8000.0
    var maxShutterSeconds = 0.5
    var isManualShutter = false
    var liveEVBias: Float = 0
    var minEVBias: Float = -3
    var maxEVBias: Float = 3
    var liveKelvin: Float = 5500
    var isManualWhiteBalance = false
    var liveLensPosition: Float = 0.5
    var isManualFocus = false {
        didSet { updatePreview() }
    }
    var isAEAFLocked = false
    var focusReticlePoint: CGPoint?
    var histogram: HistogramData = .empty
    var isHistogramEnabled = true {
        didSet { updatePreview() }
    }

    // Live-only preview assists (NEVER baked into captured stills)
    var isFocusPeakingEnabled = false {
        didSet { updatePreview() }
    }
    var autoFocusPeakingInMF = true {
        didSet { updatePreview() }
    }
    var isFocusPeakingActive: Bool {
        isFocusPeakingEnabled || (autoFocusPeakingInMF && isManualFocus)
    }
    var isHighlightZebraEnabled = false {
        didSet { updatePreview() }
    }

    let previewBridge: MetalPreviewFrameBridge
    private let bridge: CameraBridge
    var captureSession: AVCaptureSession { bridge.session }
    @ObservationIgnored private var countdown: Task<Void, Never>?
    @ObservationIgnored private var activeCaptureGeneration: UInt64 = 0
    @ObservationIgnored private var isUpdatingRecipeFromHardware = false
    @ObservationIgnored private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var previewRotationObservation: NSKeyValueObservation?
    @ObservationIgnored private var activeDeviceUniqueID: String?
    @ObservationIgnored fileprivate var wantsCamera = false
    @ObservationIgnored fileprivate var isSceneActive = true
    @ObservationIgnored private var evGraceUntil: CFTimeInterval = 0
    @ObservationIgnored private var isoGraceUntil: CFTimeInterval = 0
    @ObservationIgnored private var shutterGraceUntil: CFTimeInterval = 0
    @ObservationIgnored private var kelvinGraceUntil: CFTimeInterval = 0
    @ObservationIgnored private var focusGraceUntil: CFTimeInterval = 0

    init(filmPipeline: FilmPipeline, initialRecipe: FilmRecipe) {
        activeRecipe = initialRecipe
        previewBridge = MetalPreviewFrameBridge()
        bridge = CameraBridge(preview: previewBridge, pipeline: filmPipeline, recipe: initialRecipe)
        bridge.engine = self
        bridge.installSessionObservers()
        previewBridge.onPreviewLayerChanged = { [weak self] _ in
            self?.refreshRotationCoordinator()
        }
    }

    fileprivate func handleActiveDeviceChanged(uniqueID: String) {
        activeDeviceUniqueID = uniqueID
        refreshRotationCoordinator()
    }

    private func refreshRotationCoordinator() {
        previewRotationObservation?.invalidate()
        previewRotationObservation = nil
        rotationCoordinator = nil

        guard let deviceID = activeDeviceUniqueID,
              let device = AVCaptureDevice(uniqueID: deviceID),
              let layer = previewBridge.attachedPreviewLayer else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotationCoordinator = coordinator

        let initialAngle = coordinator.videoRotationAngleForHorizonLevelPreview
        bridge.sessionQueue.async { [bridge] in
            bridge.updatePortraitBaseAngle(initialAngle, forDeviceID: deviceID)
        }

        previewRotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.new]
        ) { [weak self] _, change in
            guard let newAngle = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      self.previewBridge.attachedPreviewLayer != nil,
                      self.activeDeviceUniqueID == deviceID else { return }
                self.bridge.sessionQueue.async { [bridge = self.bridge] in
                    bridge.updatePortraitBaseAngle(newAngle, forDeviceID: deviceID)
                }
            }
        }
    }

    private func updatePreview() {
        let parameters = activeRecipe.parameters
        let ratio = aspectRatio
        let histogramEnabled = isHistogramEnabled
        let peakingActive = isFocusPeakingActive
        let zebraEnabled = isHighlightZebraEnabled
        bridge.videoOutputQueue.async { [bridge] in
            bridge.parameters = parameters
            bridge.ratio = ratio
            bridge.histogramEnabled = histogramEnabled
            bridge.focusPeakingActive = peakingActive
            bridge.highlightZebraEnabled = zebraEnabled
        }
    }

    func requestAuthorizationAndStart() {
        wantsCamera = true
        Task {
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard wantsCamera else { return }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                authorizationState = .authorized
                guard isSceneActive else { return }
                bridge.sessionQueue.async { [bridge] in bridge.start() }
            case .denied: authorizationState = .denied
            case .restricted: authorizationState = .restricted
            case .notDetermined: authorizationState = .notDetermined
            @unknown default: authorizationState = .unavailable
            }
        }
    }

    func handleScenePhaseChange(isActive: Bool) {
        isSceneActive = isActive
        if isActive {
            guard wantsCamera, authorizationState == .authorized else { return }
            previewBridge.reset()
            bridge.sessionQueue.async { [bridge] in
                bridge.resumeIfNeeded()
            }
        } else {
            cancelCountdown()
            previewBridge.reset()
            isRunning = false
            bridge.sessionQueue.async { [bridge] in
                bridge.pauseForBackground()
            }
        }
    }

    func setCaptureOrientation(_ orientation: CaptureOrientation) {
        captureOrientation = orientation
    }

    func bindMotionMonitor(_ monitor: MotionLevelMonitor) {
        captureOrientation = monitor.physicalOrientation
        monitor.onOrientationChanged = { [weak self] orientation in
            self?.captureOrientation = orientation
        }
    }

    func setRecipe(_ recipe: FilmRecipe) {
        activeRecipe = recipe
    }

    fileprivate func applyRecipeFromHardware(_ recipe: FilmRecipe) {
        isUpdatingRecipeFromHardware = true
        defer { isUpdatingRecipeFromHardware = false }
        activeRecipe = recipe
        onRecipeSelectedFromHardware?(recipe)
    }

    func setFormat(_ requested: CaptureFormat) {
        guard supportedFormats.contains(requested) else {
            lastErrorMessage = CameraError.unsupportedFormat.localizedDescription
            return
        }
        format = requested
    }

    func clearError() {
        lastErrorMessage = nil
    }

    func cancelCountdown() {
        guard countdown != nil || countdownRemaining > 0 else { return }
        activeCaptureGeneration &+= 1
        countdown?.cancel()
        countdown = nil
        countdownRemaining = 0
        isCapturing = false
    }

    func stop() {
        wantsCamera = false
        cancelCountdown()
        previewBridge.reset()
        isRunning = false
        bridge.sessionQueue.async { [bridge] in
            if bridge.session.isRunning {
                bridge.session.stopRunning()
            }
        }
    }

    func switchCamera() {
        guard isRunning, !isCapturing, !isInterrupted else { return }
        let front = !isUsingFrontCamera
        bridge.sessionQueue.async { [bridge] in
            do {
                try bridge.configure(front: front)
            } catch {
                bridge.publish { $0.lastErrorMessage = error.localizedDescription }
            }
        }
    }

    func updateCameraControlRecipes(_ recipes: [FilmRecipe]) {
        bridge.sessionQueue.async { [bridge] in bridge.updateRecipes(recipes) }
    }

    func selectLens(_ lens: LensOption) {
        guard !isCapturing else { return }
        bridge.rampZoom(toDisplayFactor: lens.zoomFactor, rate: 10.0)
    }

    func setZoomFactor(_ factor: CGFloat) {
        guard !isCapturing else { return }
        bridge.setZoomImmediate(displayFactor: factor)
    }

    fileprivate func applyZoom(_ factor: CGFloat) {
        currentZoomFactor = factor
        guard !availableLenses.isEmpty else {
            activeFocalLength35mm = max(13, Int((24.0 * factor).rounded()))
            return
        }
        // Highlight the highest optical stop <= current zoom (with tiny tolerance for float precision).
        let activeLens = availableLenses.last(where: { $0.zoomFactor <= factor + 0.03 }) ?? availableLenses[0]
        selectedLensID = activeLens.id

        // Piecewise monotonic focal-length calculation across optical stops so continuous pinch zoom
        // hits every optical stop cleanly and never steps backwards.
        if factor <= availableLenses[0].zoomFactor {
            let first = availableLenses[0]
            let mm = Double(first.focalLength35mm) * Double(factor) / max(Double(first.zoomFactor), 0.01)
            activeFocalLength35mm = max(1, Int(mm.rounded()))
        } else if let upperIndex = availableLenses.firstIndex(where: { $0.zoomFactor >= factor }), upperIndex > 0 {
            let lower = availableLenses[upperIndex - 1]
            let upper = availableLenses[upperIndex]
            let span = max(Double(upper.zoomFactor - lower.zoomFactor), 0.0001)
            let t = Double(factor - lower.zoomFactor) / span
            let interpolated = Double(lower.focalLength35mm)
                + (Double(upper.focalLength35mm) - Double(lower.focalLength35mm)) * t
            activeFocalLength35mm = max(1, Int(interpolated.rounded()))
        } else {
            let last = availableLenses[availableLenses.count - 1]
            let mm = Double(last.focalLength35mm) * Double(factor) / max(Double(last.zoomFactor), 0.01)
            activeFocalLength35mm = max(1, Int(mm.rounded()))
        }
    }

    func focusAndExpose(at normalizedPoint: CGPoint, lock: Bool) {
        let clampedViewPoint = CGPoint(
            x: min(1, max(0, normalizedPoint.x)),
            y: min(1, max(0, normalizedPoint.y))
        )
        let sensorPoint = previewBridge.sensorPointOfInterest(
            forViewNormalizedPoint: clampedViewPoint,
            isFrontCamera: isUsingFrontCamera,
            fallbackAspectRatio: aspectRatio
        )
        bridge.adjust { device in
            let focus: AVCaptureDevice.FocusMode = lock ? .locked : .autoFocus
            let exposure: AVCaptureDevice.ExposureMode = lock ? .locked : .autoExpose
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = sensorPoint }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = sensorPoint }
            if device.isFocusModeSupported(focus) { device.focusMode = focus }
            if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
        } then: { camera in
            camera.focusReticlePoint = clampedViewPoint
            camera.isAEAFLocked = lock
            camera.isManualFocus = false
            camera.isManualISO = false
            camera.isManualShutter = false
        }
    }

    func unlockAEAF() {
        bridge.adjust { device in
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        } then: { camera in
            camera.focusReticlePoint = nil
            camera.isAEAFLocked = false
            camera.isManualFocus = false
            camera.isManualISO = false
            camera.isManualShutter = false
        }
    }

    func adjustEVBias(by delta: Float) {
        let clamped = min(maxEVBias, max(minEVBias, liveEVBias + delta))
        setEVBias(clamped)
    }

    func setEVBias(_ value: Float) {
        let clamped = min(maxEVBias, max(minEVBias, value))
        liveEVBias = clamped
        evGraceUntil = CACurrentMediaTime() + 0.25
        bridge.adjust { device in
            let bias = min(device.maxExposureTargetBias, max(device.minExposureTargetBias, clamped))
            device.setExposureTargetBias(bias, completionHandler: nil)
        }
    }

    fileprivate func applyHardwareEVBias(_ bias: Float) {
        liveEVBias = min(maxEVBias, max(minEVBias, bias))
        evGraceUntil = CACurrentMediaTime() + 0.25
    }

    func setManualISO(_ iso: Float) {
        let clamped = min(maxISO, max(minISO, iso))
        liveISO = clamped
        isoGraceUntil = CACurrentMediaTime() + 0.25
        bridge.adjust { device in
            guard device.isExposureModeSupported(.custom) else { throw CameraError.unsupportedControl }
            let format = device.activeFormat
            let value = min(format.maxISO, max(format.minISO, clamped))
            device.setExposureModeCustom(
                duration: AVCaptureDevice.currentExposureDuration,
                iso: value,
                completionHandler: nil
            )
        } then: { camera in
            camera.isManualISO = true
            camera.isAEAFLocked = false
        }
    }

    func setManualShutter(seconds: Double) {
        let clamped = min(maxShutterSeconds, max(minShutterSeconds, seconds))
        liveShutterSeconds = clamped
        shutterGraceUntil = CACurrentMediaTime() + 0.25
        bridge.adjust { device in
            guard device.isExposureModeSupported(.custom) else { throw CameraError.unsupportedControl }
            let format = device.activeFormat
            let time = CMTime(seconds: clamped, preferredTimescale: 1_000_000_000)
            let duration = min(format.maxExposureDuration, max(format.minExposureDuration, time))
            device.setExposureModeCustom(duration: duration, iso: AVCaptureDevice.currentISO, completionHandler: nil)
        } then: { camera in
            camera.isManualShutter = true
            camera.isAEAFLocked = false
        }
    }

    func resetExposureToAuto() {
        isoGraceUntil = 0
        shutterGraceUntil = 0
        bridge.adjust { device in
            guard device.isExposureModeSupported(.continuousAutoExposure) else { throw CameraError.unsupportedControl }
            device.exposureMode = .continuousAutoExposure
        } then: { camera in
            camera.isManualISO = false
            camera.isManualShutter = false
            camera.isAEAFLocked = false
        }
    }

    func setManualKelvin(_ kelvin: Float) {
        let clamped = min(10_000, max(2000, kelvin))
        liveKelvin = clamped
        kelvinGraceUntil = CACurrentMediaTime() + 0.25
        bridge.adjust { device in
            guard device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else {
                throw CameraError.unsupportedControl
            }
            var gains = device.deviceWhiteBalanceGains(for: .init(temperature: clamped, tint: 0))
            let limit = device.maxWhiteBalanceGain
            gains.redGain = min(limit, max(1, gains.redGain))
            gains.greenGain = min(limit, max(1, gains.greenGain))
            gains.blueGain = min(limit, max(1, gains.blueGain))
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        } then: { $0.isManualWhiteBalance = true }
    }

    func resetWhiteBalanceToAuto() {
        kelvinGraceUntil = 0
        bridge.adjust { device in
            guard device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) else {
                throw CameraError.unsupportedControl
            }
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        } then: { $0.isManualWhiteBalance = false }
    }

    func setManualFocus(_ lensPosition: Float) {
        let clamped = min(1, max(0, lensPosition))
        liveLensPosition = clamped
        focusGraceUntil = CACurrentMediaTime() + 0.25
        bridge.adjust { device in
            guard device.isLockingFocusWithCustomLensPositionSupported else { throw CameraError.unsupportedControl }
            device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
        } then: { camera in
            camera.isManualFocus = true
            camera.isAEAFLocked = false
        }
    }

    func resetFocusToAuto() {
        focusGraceUntil = 0
        bridge.adjust { device in
            guard device.isFocusModeSupported(.continuousAutoFocus) else { throw CameraError.unsupportedControl }
            device.focusMode = .continuousAutoFocus
        } then: { camera in
            camera.isManualFocus = false
            camera.isAEAFLocked = false
            camera.focusReticlePoint = nil
        }
    }

    fileprivate func applyTelemetry(
        iso: Float,
        shutter: Double,
        evBias: Float,
        lensPosition: Float,
        kelvin: Float
    ) {
        let now = CACurrentMediaTime()
        if now >= isoGraceUntil { liveISO = iso }
        if now >= shutterGraceUntil { liveShutterSeconds = shutter }
        if now >= evGraceUntil { liveEVBias = evBias }
        if now >= focusGraceUntil { liveLensPosition = lensPosition }
        if now >= kelvinGraceUntil { liveKelvin = kelvin }
    }

    func capturePhoto() {
        guard isRunning, !isCapturing, !isInterrupted else { return }
        isCapturing = true
        countdownRemaining = timerSeconds
        activeCaptureGeneration &+= 1
        let generation = activeCaptureGeneration

        countdown = Task { [weak self] in
            guard let self else { return }
            while self.countdownRemaining > 0 {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    if self.activeCaptureGeneration == generation {
                        self.countdown = nil
                        self.countdownRemaining = 0
                        self.isCapturing = false
                    }
                    return
                }
                if Task.isCancelled || self.activeCaptureGeneration != generation {
                    if self.activeCaptureGeneration == generation {
                        self.countdown = nil
                        self.countdownRemaining = 0
                        self.isCapturing = false
                    }
                    return
                }
                self.countdownRemaining -= 1
            }

            guard !Task.isCancelled, self.activeCaptureGeneration == generation else { return }
            self.countdown = nil

            guard self.isRunning, !self.isInterrupted else {
                self.isCapturing = false
                return
            }

            let shot = Shot(
                format: self.format,
                flash: self.flashMode,
                recipe: self.activeRecipe,
                ratio: self.aspectRatio,
                orientation: self.captureOrientation,
                focalLength: self.activeFocalLength35mm,
                model: UIDevice.current.model
            )
            self.bridge.sessionQueue.async { [bridge = self.bridge] in
                bridge.capture(shot)
            }
        }
    }
}

// Session, device, control, and capture delegate state belong to sessionQueue.
// Video configuration and frame timestamps belong to videoOutputQueue.
private final class CameraBridge: NSObject, @unchecked Sendable {
    @MainActor weak var engine: CameraEngine?
    let session = AVCaptureSession()
    let sessionQueue = DispatchQueue(label: "koma.camera.session", qos: .userInitiated)
    let videoOutputQueue = DispatchQueue(label: "koma.camera.video", qos: .userInteractive)
    private let controlsQueue = DispatchQueue(label: "koma.camera.controls")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var recipes: [FilmRecipe] = []
    private var selectedRecipeID: UUID
    private var picker: AVCaptureIndexPicker?
    private var activePhotoDelegates: [Int64: PhotoDelegate] = [:]
    private var zoomObservation: NSKeyValueObservation?
    private var rampObservation: NSKeyValueObservation?
    private var notificationTokens: [NSObjectProtocol] = []
    private var currentOrientation: CaptureOrientation = .portrait
    private var portraitBaseAngle: CGFloat = 90
    private var cachedPortraitBaseByDeviceID: [String: CGFloat] = [:]
    private(set) var wideZoom: CGFloat = 1
    private var baseFormats: [CaptureFormat] = [.heif]
    private var bayerFormat: OSType?
    private var proRAWFormat: OSType?
    private var lastPublishedZoom: CGFloat = -1
    private var lastPublishedFormats: [CaptureFormat] = []

    private let preview: MetalPreviewFrameBridge
    private let pipeline: FilmPipeline
    private let histogramCalculator: HistogramCalculator
    var parameters: RecipeParameters
    var ratio: AspectRatio = .fourThree
    var histogramEnabled = true
    var focusPeakingActive = false
    var highlightZebraEnabled = false
    var fallbackPreviewOrientation: CGImagePropertyOrientation?
    private var lastHistogram = 0.0
    private var lastTelemetry = 0.0

    init(preview: MetalPreviewFrameBridge, pipeline: FilmPipeline, recipe: FilmRecipe) {
        self.preview = preview
        self.pipeline = pipeline
        histogramCalculator = HistogramCalculator(context: preview.ciContext)
        parameters = recipe.parameters
        selectedRecipeID = recipe.id
    }

    deinit {
        zoomObservation?.invalidate()
        rampObservation?.invalidate()
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func installSessionObservers() {
        let center = NotificationCenter.default

        let interruptedToken = center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let rawReason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            let reason = rawReason.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            self.handleInterruption(reason: reason)
        }

        let endedToken = center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            self?.handleInterruptionEnded()
        }

        let errorToken = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self.handleRuntimeError(error)
        }

        notificationTokens = [interruptedToken, endedToken, errorToken]
    }

    private func handleInterruption(reason: AVCaptureSession.InterruptionReason?) {
        let message: String?
        let reasonLabel: String?
        switch reason {
        case .videoDeviceNotAvailableInBackground:
            message = nil
            reasonLabel = nil
        case .audioDeviceInUseByAnotherClient, .videoDeviceInUseByAnotherClient:
            reasonLabel = "相机正被其他应用或通话占用"
            message = "相机正被其他应用或通话占用，结束后将自动恢复。"
        case .videoDeviceNotAvailableWithMultipleForegroundApps:
            reasonLabel = "分屏多任务下无法使用相机"
            message = "分屏多任务下暂不支持使用相机。"
        case .videoDeviceNotAvailableDueToSystemPressure:
            reasonLabel = "设备温度较高，相机已暂停保护"
            message = "设备温度较高，相机已暂停保护，降温后将自动恢复。"
        default:
            reasonLabel = "相机已暂时中断"
            message = nil
        }

        preview.reset()
        publish { camera in
            camera.cancelCountdown()
            camera.isInterrupted = true
            camera.interruptionReason = reasonLabel
            camera.isRunning = false
            if let message {
                camera.lastErrorMessage = message
            }
        }
    }

    private func handleInterruptionEnded() {
        preview.reset()
        publish { camera in
            camera.isInterrupted = false
            camera.interruptionReason = nil
            camera.lastErrorMessage = nil
            let shouldResume = camera.wantsCamera && camera.isSceneActive && camera.authorizationState == .authorized
            if shouldResume {
                self.sessionQueue.async { [self] in
                    self.resumeIfNeeded()
                }
            }
        }
    }

    private func handleRuntimeError(_ error: AVError?) {
        let isMediaReset = error?.code == .mediaServicesWereReset
        let description = isMediaReset
            ? "系统相机服务已重置，正在尝试恢复…"
            : (error?.localizedDescription ?? "相机运行出现异常，正在尝试恢复。")

        preview.reset()
        sessionQueue.async { [self] in
            let sessionRunning = session.isRunning
            if !sessionRunning {
                let staleDelegates = activePhotoDelegates.values
                activePhotoDelegates.removeAll()
                for delegate in staleDelegates {
                    delegate.cancelSilently()
                }
                session.controls.first { $0 is AVCaptureSystemZoomSlider }?.isEnabled = true
            }
            publish { camera in
                camera.cancelCountdown()
                if !sessionRunning {
                    camera.isRunning = false
                    camera.isCapturing = false
                }
                camera.lastErrorMessage = description
                let shouldRecover = camera.wantsCamera && camera.isSceneActive && camera.authorizationState == .authorized
                if shouldRecover {
                    self.sessionQueue.async { [self] in
                        self.recoverAfterRuntimeError(mediaReset: isMediaReset)
                    }
                }
            }
        }
    }

    private func recoverAfterRuntimeError(mediaReset: Bool) {
        do {
            if mediaReset || input == nil {
                let wasFront = input?.device.position == .front
                try configure(front: wasFront)
            }
            if !session.isRunning {
                session.startRunning()
            }
            let running = session.isRunning
            publish { camera in
                camera.isRunning = running && camera.wantsCamera && camera.isSceneActive
                camera.isInterrupted = false
                camera.interruptionReason = nil
                if running {
                    camera.lastErrorMessage = nil
                } else {
                    camera.lastErrorMessage = "相机恢复失败，请重新进入拍摄页。"
                }
            }
        } catch {
            publish { camera in
                camera.isRunning = false
                camera.isCapturing = false
                camera.lastErrorMessage = error.localizedDescription
            }
        }
    }

    func publish(_ update: @escaping @MainActor @Sendable (CameraEngine) -> Void) {
        DispatchQueue.main.async { [weak self] in
            if let engine = self?.engine { update(engine) }
        }
    }

    func adjust(_ change: @escaping @Sendable (AVCaptureDevice) throws -> Void,
                then update: @escaping @MainActor @Sendable (CameraEngine) -> Void = { _ in }) {
        sessionQueue.async { [self] in
            guard let device = input?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                try change(device)
                publish(update)
            } catch {
                publish { $0.lastErrorMessage = error.localizedDescription }
            }
        }
    }

    func updateOrientation(_ orientation: CaptureOrientation) {
        currentOrientation = orientation
        if let device = input?.device {
            applyPhotoOutputOrientation(orientation: orientation, device: device)
        }
    }

    func updatePortraitBaseAngle(_ angle: CGFloat, forDeviceID deviceID: String) {
        let normalized = CaptureOrientation.normalizeQuarterTurn(angle)
        cachedPortraitBaseByDeviceID[deviceID] = normalized
        guard let device = input?.device, device.uniqueID == deviceID else { return }

        let isFront = device.position == .front
        let currentVideoAngle = videoOutput.connection(with: .video).map {
            CaptureOrientation.normalizeQuarterTurn($0.videoRotationAngle)
        }
        let currentVideoMirrored = videoOutput.connection(with: .video)?.isVideoMirrored

        if portraitBaseAngle == normalized,
           currentVideoAngle == normalized,
           currentVideoMirrored == isFront {
            return
        }

        portraitBaseAngle = normalized
        session.beginConfiguration()
        applyVideoOutputOrientation(portraitAngle: normalized, isFront: isFront)
        applyPhotoOutputOrientation(orientation: currentOrientation, device: device)
        session.commitConfiguration()
    }

    private func resolveInitialPortraitBaseAngle(
        for device: AVCaptureDevice,
        orientation: CaptureOrientation
    ) -> CGFloat {
        if let cached = cachedPortraitBaseByDeviceID[device.uniqueID] {
            return cached
        }
        if #available(iOS 27.0, *) {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            let angle = CaptureOrientation.normalizeQuarterTurn(
                coordinator.videoRotationAngleRelative(toDeviceOrientation: .portrait)
            )
            cachedPortraitBaseByDeviceID[device.uniqueID] = angle
            return angle
        }
        // iOS 18.0–26.x initial estimate before MTKView's CALayer binds on @MainActor.
        // `videoRotationAngleForHorizonLevelCapture` works even when `previewLayer` is nil.
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        let captureAngle = CaptureOrientation.normalizeQuarterTurn(
            coordinator.videoRotationAngleForHorizonLevelCapture
        )
        return orientation.portraitBaseAngle(
            fromCaptureAngle: captureAngle,
            isFrontCamera: device.position == .front
        )
    }

    private func resolvedPhotoRotationAngle(
        for orientation: CaptureOrientation,
        device: AVCaptureDevice
    ) -> CGFloat {
        if #available(iOS 27.0, *) {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            return CaptureOrientation.normalizeQuarterTurn(
                coordinator.videoRotationAngleRelative(toDeviceOrientation: orientation.avCaptureVideoOrientation)
            )
        }
        return orientation.photoVideoRotationAngle(
            portraitBaseAngle: portraitBaseAngle,
            isFrontCamera: device.position == .front
        )
    }

    private func applyVideoOutputOrientation(portraitAngle: CGFloat, isFront: Bool) {
        let targetAngle = CaptureOrientation.normalizeQuarterTurn(portraitAngle)
        var appliedAngle: CGFloat = 0
        var appliedMirroring = false

        if let video = videoOutput.connection(with: .video) {
            if video.isVideoRotationAngleSupported(targetAngle) {
                video.videoRotationAngle = targetAngle
                appliedAngle = targetAngle
            } else {
                appliedAngle = CaptureOrientation.normalizeQuarterTurn(video.videoRotationAngle)
            }
            if video.isVideoMirroringSupported {
                video.automaticallyAdjustsVideoMirroring = false
                video.isVideoMirrored = isFront
                appliedMirroring = isFront
            }
        }

        let remainingRotation = CaptureOrientation.normalizeQuarterTurn(targetAngle - appliedAngle)
        let needsFallbackMirror = isFront && !appliedMirroring
        let fallback: CGImagePropertyOrientation? = (remainingRotation == 0 && !needsFallbackMirror)
            ? nil
            : Self.ciImageOrientation(
                clockwiseRotation: remainingRotation,
                mirroredHorizontally: needsFallbackMirror
            )

        preview.updateSensorOrientation(rotationAngle: targetAngle, isMirrored: isFront)
        videoOutputQueue.async { [self] in
            self.fallbackPreviewOrientation = fallback
        }
    }

    private func applyPhotoOutputOrientation(orientation: CaptureOrientation, device: AVCaptureDevice) {
        guard let photo = photoOutput.connection(with: .video) else { return }
        let isFront = device.position == .front
        let angle = resolvedPhotoRotationAngle(for: orientation, device: device)
        if photo.isVideoRotationAngleSupported(angle) {
            photo.videoRotationAngle = angle
        }
        if photo.isVideoMirroringSupported {
            photo.automaticallyAdjustsVideoMirroring = false
            photo.isVideoMirrored = isFront
        }
    }

    private static func ciImageOrientation(
        clockwiseRotation: CGFloat,
        mirroredHorizontally: Bool
    ) -> CGImagePropertyOrientation {
        switch (Int(CaptureOrientation.normalizeQuarterTurn(clockwiseRotation).rounded()), mirroredHorizontally) {
        case (0, false): return .up
        case (0, true): return .upMirrored
        case (90, false): return .right
        case (90, true): return .leftMirrored
        case (180, false): return .down
        case (180, true): return .downMirrored
        case (270, false): return .left
        case (270, true): return .rightMirrored
        default: return .up
        }
    }

    func start() {
        do {
            if input == nil {
                try configure(front: false)
            }
            if !session.isRunning {
                session.startRunning()
            }
            guard session.isRunning else { throw CameraError.unavailable }
            publish { camera in
                camera.isInterrupted = false
                camera.interruptionReason = nil
                camera.isRunning = camera.wantsCamera && camera.isSceneActive
            }
        } catch {
            publish {
                $0.authorizationState = .unavailable
                $0.isRunning = false
                $0.isCapturing = false
                $0.lastErrorMessage = error.localizedDescription
            }
        }
    }

    func pauseForBackground() {
        if let device = input?.device, device.isRampingVideoZoom {
            try? device.lockForConfiguration()
            device.cancelVideoZoomRamp()
            device.unlockForConfiguration()
        }
        if session.isRunning {
            session.stopRunning()
        }
    }

    func resumeIfNeeded() {
        do {
            if input == nil {
                try configure(front: false)
            }
            if !session.isRunning {
                session.startRunning()
            }
            let running = session.isRunning
            let hasActiveCapture = !activePhotoDelegates.isEmpty
            publish { camera in
                camera.isInterrupted = false
                camera.interruptionReason = nil
                camera.isRunning = running && camera.wantsCamera && camera.isSceneActive
                if !hasActiveCapture, camera.countdownRemaining == 0 {
                    camera.isCapturing = false
                }
            }
        } catch {
            publish { camera in
                camera.isRunning = false
                camera.isCapturing = false
                camera.lastErrorMessage = error.localizedDescription
            }
        }
    }

    func rampZoom(toDisplayFactor displayFactor: CGFloat, rate: Float) {
        sessionQueue.async { [self] in
            guard let device = input?.device else { return }
            let target = min(
                device.maxAvailableVideoZoomFactor,
                max(device.minAvailableVideoZoomFactor, displayFactor * wideZoom)
            )
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if device.isRampingVideoZoom {
                    device.cancelVideoZoomRamp()
                }
                if abs(device.videoZoomFactor - target) < 0.005 {
                    device.videoZoomFactor = target
                } else {
                    device.ramp(toVideoZoomFactor: target, withRate: rate)
                }
                publishZoom(device, force: true)
            } catch {
                publish { $0.lastErrorMessage = error.localizedDescription }
            }
        }
    }

    func setZoomImmediate(displayFactor: CGFloat) {
        sessionQueue.async { [self] in
            guard let device = input?.device else { return }
            let target = min(
                device.maxAvailableVideoZoomFactor,
                max(device.minAvailableVideoZoomFactor, displayFactor * wideZoom)
            )
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if device.isRampingVideoZoom {
                    device.cancelVideoZoomRamp()
                }
                device.videoZoomFactor = target
                publishZoom(device, force: true)
            } catch {
                publish { $0.lastErrorMessage = error.localizedDescription }
            }
        }
    }

    func configure(front: Bool) throws {
        zoomObservation?.invalidate()
        zoomObservation = nil
        rampObservation?.invalidate()
        rampObservation = nil

        let types: [AVCaptureDevice.DeviceType] = front
            ? [.builtInWideAngleCamera]
            : [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let position: AVCaptureDevice.Position = front ? .front : .back
        guard let device = types.lazy.compactMap({
            AVCaptureDevice.default($0, for: .video, position: position)
        }).first else { throw CameraError.unavailable }
        let next = try AVCaptureDeviceInput(device: device)

        session.beginConfiguration()
        var committed = false
        defer {
            if !committed { session.commitConfiguration() }
        }

        session.sessionPreset = .photo
        let previousInput = input
        if let previousInput { session.removeInput(previousInput) }
        guard session.canAddInput(next) else {
            if let previousInput { session.addInput(previousInput) }
            throw CameraError.unavailable
        }
        session.addInput(next)

        if previousInput == nil {
            guard session.canAddOutput(photoOutput) else {
                session.removeInput(next)
                throw CameraError.unavailable
            }
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality

            guard session.canAddOutput(videoOutput) else {
                session.removeOutput(photoOutput)
                session.removeInput(next)
                throw CameraError.unavailable
            }
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoOutputQueue)
            session.addOutput(videoOutput)
        }
        input = next

        portraitBaseAngle = resolveInitialPortraitBaseAngle(for: device, orientation: currentOrientation)
        applyVideoOutputOrientation(portraitAngle: portraitBaseAngle, isFront: front)
        applyPhotoOutputOrientation(orientation: currentOrientation, device: device)

        let activeFormat = device.activeFormat
        if let dimensions = Self.bestPhotoDimensions(for: activeFormat) {
            photoOutput.maxPhotoDimensions = dimensions
        }

        // Explicitly disable ProRAW on unsupported devices (e.g., front camera) and enable on supported ones.
        photoOutput.isAppleProRAWEnabled = photoOutput.isAppleProRAWSupported

        installControls(device)
        session.commitConfiguration()
        committed = true

        // Re-check ProRAW enablement after commitConfiguration in case input swap updated capabilities on commit.
        if photoOutput.isAppleProRAWEnabled != photoOutput.isAppleProRAWSupported {
            session.beginConfiguration()
            photoOutput.isAppleProRAWEnabled = photoOutput.isAppleProRAWSupported
            session.commitConfiguration()
        }

        refreshCachedFormats()

        let lenses = lensOptions(device)
        try device.lockForConfiguration()
        if device.isRampingVideoZoom {
            device.cancelVideoZoomRamp()
        }
        let initialZoom = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, wideZoom))
        device.videoZoomFactor = initialZoom
        device.unlockForConfiguration()

        preview.reset()
        installZoomObservers(on: device)

        let minISO = activeFormat.minISO
        let maxISO = activeFormat.maxISO
        let shortest = activeFormat.minExposureDuration.seconds
        let longest = activeFormat.maxExposureDuration.seconds
        let minEV = device.minExposureTargetBias
        let maxEV = device.maxExposureTargetBias
        let deviceID = device.uniqueID
        publish { camera in
            camera.isUsingFrontCamera = front
            camera.availableLenses = lenses
            camera.minISO = minISO
            camera.maxISO = maxISO
            camera.minShutterSeconds = shortest
            camera.maxShutterSeconds = longest
            camera.minEVBias = minEV
            camera.maxEVBias = maxEV
            camera.isManualISO = false
            camera.isManualShutter = false
            camera.isManualFocus = false
            camera.isManualWhiteBalance = false
            camera.isAEAFLocked = false
            camera.focusReticlePoint = nil
            camera.lastErrorMessage = nil
            camera.handleActiveDeviceChanged(uniqueID: deviceID)
        }
        publishZoom(device, force: true)
    }

    private func installZoomObservers(on device: AVCaptureDevice) {
        let observedID = device.uniqueID
        zoomObservation = device.observe(\.videoZoomFactor, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            self.sessionQueue.async { [self] in
                guard let activeDevice = self.input?.device, activeDevice.uniqueID == observedID else { return }
                self.publishZoom(activeDevice, force: false)
            }
        }
        rampObservation = device.observe(\.isRampingVideoZoom, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            self.sessionQueue.async { [self] in
                guard let activeDevice = self.input?.device, activeDevice.uniqueID == observedID else { return }
                self.publishZoom(activeDevice, force: true)
            }
        }
    }

    private func refreshCachedFormats() {
        let rawTypes = photoOutput.availableRawPhotoPixelFormatTypes
        proRAWFormat = photoOutput.isAppleProRAWEnabled
            ? rawTypes.first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat)
            : nil
        bayerFormat = rawTypes.first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat)

        var formats: [CaptureFormat] = []
        let codecs = photoOutput.availablePhotoCodecTypes
        if codecs.contains(.hevc) || codecs.contains(.jpeg) || !photoOutput.availablePhotoFileTypes.isEmpty {
            formats.append(.heif)
        }
        if proRAWFormat != nil {
            formats.append(.proRAW)
        }
        if formats.isEmpty {
            formats = [.heif]
        }
        baseFormats = formats
    }

    private static func bestPhotoDimensions(for format: AVCaptureDevice.Format) -> CMVideoDimensions? {
        format.supportedMaxPhotoDimensions
            .filter { $0.width > 0 && $0.height > 0 }
            .max { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }
    }

    private static func safeCapturePhotoDimensions(
        for format: AVCaptureDevice.Format,
        limit: CMVideoDimensions
    ) -> CMVideoDimensions? {
        format.supportedMaxPhotoDimensions
            .filter {
                $0.width > 0 && $0.height > 0
                    && $0.width <= limit.width && $0.height <= limit.height
            }
            .max { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }
    }

    private func lensOptions(_ device: AVCaptureDevice) -> [LensOption] {
        let cameras = device.isVirtualDevice ? device.constituentDevices : [device]
        let factors = [CGFloat(1)] + device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let wideIndex = cameras.firstIndex { $0.deviceType == .builtInWideAngleCamera } ?? 0
        wideZoom = factors.indices.contains(wideIndex) ? factors[wideIndex] : 1
        var lenses: [LensOption] = []
        for (camera, factor) in zip(cameras, factors) {
            let zoom = factor / max(wideZoom, 0.01)
            let mm: Int
            switch camera.deviceType {
            case .builtInUltraWideCamera:
                mm = 13
            case .builtInTelephotoCamera:
                switch Int(zoom.rounded()) {
                case 3: mm = 77
                case 4: mm = 100
                case 5: mm = 120
                default: mm = Int((24 * zoom).rounded())
                }
            default:
                mm = 24
            }
            lenses.append(LensOption(
                id: String(mm),
                focalLength35mm: mm,
                displayLabel: String(mm),
                zoomFactor: zoom,
                aperture: Double(camera.lensAperture)
            ))
        }
        if device.position == .back,
           cameras.indices.contains(wideIndex),
           device.maxAvailableVideoZoomFactor >= 2 * wideZoom,
           !lenses.contains(where: { $0.focalLength35mm == 48 }) {
            lenses.append(LensOption(
                id: "48",
                focalLength35mm: 48,
                displayLabel: "48",
                zoomFactor: 2,
                aperture: Double(cameras[wideIndex].lensAperture)
            ))
        }
        return lenses.sorted { $0.zoomFactor < $1.zoomFactor }
    }

    func publishZoom(_ device: AVCaptureDevice, force: Bool = false) {
        let factor = device.videoZoomFactor / max(wideZoom, 0.01)
        var formats = baseFormats
        // Bayer RAW requires native 1.0x unzoomed sensor readout and no active zoom ramp.
        let canBayerRAW = bayerFormat != nil
            && abs(device.videoZoomFactor - 1.0) < 0.001
            && !device.isRampingVideoZoom
        if canBayerRAW {
            formats.append(.raw)
        }
        if !force, abs(factor - lastPublishedZoom) < 0.001, formats == lastPublishedFormats {
            return
        }
        lastPublishedZoom = factor
        lastPublishedFormats = formats
        let supported = formats
        publish { camera in
            camera.applyZoom(factor)
            camera.supportedFormats = supported
            if !supported.contains(camera.format), let first = supported.first {
                camera.format = first
            }
        }
    }
}

extension CameraBridge: AVCaptureSessionControlsDelegate {
    private func installControls(_ device: AVCaptureDevice) {
        guard session.supportsControls else { return }
        session.setControlsDelegate(self, queue: controlsQueue)
        for control in session.controls { session.removeControl(control) }
        picker = nil

        if device.maxAvailableVideoZoomFactor > device.minAvailableVideoZoomFactor {
            // Action runs on @MainActor only when changed by hardware Camera Control;
            // never write back to device.videoZoomFactor here to avoid feedback loops.
            let zoom = AVCaptureSystemZoomSlider(device: device) { [weak self] _ in
                guard let self else { return }
                self.sessionQueue.async { [self] in
                    if let activeDevice = self.input?.device {
                        self.publishZoom(activeDevice, force: true)
                    }
                }
            }
            if session.canAddControl(zoom) { session.addControl(zoom) }
        }

        if device.maxExposureTargetBias > device.minExposureTargetBias {
            // Action runs on @MainActor only when changed by hardware Camera Control;
            // update UI readout directly without writing back to device.setExposureTargetBias.
            let exposure = AVCaptureSystemExposureBiasSlider(device: device) { [weak self] bias in
                guard let self, let engine = self.engine else { return }
                engine.applyHardwareEVBias(bias)
            }
            if session.canAddControl(exposure) { session.addControl(exposure) }
        }

        installPicker()
    }

    func updateRecipes(_ recipes: [FilmRecipe]) {
        self.recipes = recipes
        guard input != nil, session.supportsControls else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if let picker { session.removeControl(picker) }
        picker = nil
        installPicker()
    }

    private func installPicker() {
        guard !recipes.isEmpty else { return }
        let film = AVCaptureIndexPicker(
            "Film",
            symbolName: "camera.filters",
            localizedIndexTitles: recipes.map(\.name)
        )
        // selectedIndex must only be read/written on the action queue (sessionQueue).
        film.setActionQueue(sessionQueue) { [weak self, weak film] index in
            guard let self, let film, picker === film, recipes.indices.contains(index) else { return }
            let recipe = recipes[index]
            selectedRecipeID = recipe.id
            publish { camera in
                camera.applyRecipeFromHardware(recipe)
            }
        }
        guard session.canAddControl(film) else { return }
        session.addControl(film)
        picker = film
        selectRecipe(selectedRecipeID)
    }

    func selectRecipe(_ id: UUID) {
        selectedRecipeID = id
        if let picker, let index = recipes.firstIndex(where: { $0.id == id }), picker.selectedIndex != index {
            picker.selectedIndex = index
        }
    }

    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}

extension CameraBridge: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // AVCaptureVideoDataOutput applies hardware rotation & front mirroring via RotationCoordinator.
        // Only apply CIImage orientation if the connection could not perform it natively.
        var uncropped = CIImage(cvPixelBuffer: buffer)
        if let fallbackPreviewOrientation {
            uncropped = uncropped.oriented(fallbackPreviewOrientation)
        }
        let graded = pipeline.apply(to: uncropped, parameters: parameters, aspectRatio: ratio, isLivePreview: true)

        let now = CACurrentMediaTime()
        // Measure histogram on graded photographic pixels BEFORE applying preview-only peaking/zebra overlays.
        if histogramEnabled, now - lastHistogram >= 1.0 / 8 {
            lastHistogram = now
            let data = histogramCalculator.compute(from: graded)
            publish { if $0.isHistogramEnabled { $0.histogram = data } }
        }

        // Apply live-only preview overlays strictly on videoOutputQueue — never baked into stills.
        var displayFrame = graded
        if highlightZebraEnabled {
            displayFrame = pipeline.applyHighlightZebra(to: displayFrame)
        }
        if focusPeakingActive {
            displayFrame = pipeline.applyFocusPeaking(to: displayFrame)
        }
        preview.submit(frame: displayFrame, uncroppedExtent: uncropped.extent)

        if now - lastTelemetry >= 1.0 / 6 {
            lastTelemetry = now
            sessionQueue.async { [self] in
                guard let device = input?.device else { return }
                let iso = device.iso
                let shutter = device.exposureDuration.seconds
                let bias = device.exposureTargetBias
                let position = device.lensPosition
                let kelvin = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains).temperature
                publish { camera in
                    camera.applyTelemetry(
                        iso: iso,
                        shutter: shutter,
                        evBias: bias,
                        lensPosition: position,
                        kelvin: kelvin
                    )
                }
            }
        }
    }
}

private struct Shot: Sendable {
    let format: CaptureFormat
    let flash: FlashPreference
    let recipe: FilmRecipe
    let ratio: AspectRatio
    let orientation: CaptureOrientation
    let focalLength: Int
    let model: String
}

extension CameraBridge {
    func capture(_ shot: Shot) {
        guard let device = input?.device, session.isRunning else {
            publish {
                $0.isCapturing = false
                $0.lastErrorMessage = CameraError.unavailable.localizedDescription
            }
            return
        }

        // Stop any in-flight zoom ramp so focal length & Bayer RAW 1.0x checks are deterministic.
        if device.isRampingVideoZoom {
            do {
                try device.lockForConfiguration()
                device.cancelVideoZoomRamp()
                device.unlockForConfiguration()
            } catch {
                // Non-fatal: continue with current zoom factor.
            }
        }

        let photoConnection = photoOutput.connection(with: .video)
        applyPhotoOutputOrientation(orientation: shot.orientation, device: device)

        // Re-validate capabilities live against photoOutput so back/front switches or zoom never throw.
        refreshCachedFormats()
        let liveRawTypes = photoOutput.availableRawPhotoPixelFormatTypes
        let liveCodecs = photoOutput.availablePhotoCodecTypes

        let settings: AVCapturePhotoSettings
        switch shot.format {
        case .heif:
            if liveCodecs.contains(.hevc) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else if liveCodecs.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
        case .proRAW:
            guard photoOutput.isAppleProRAWEnabled,
                  let liveProRAW = liveRawTypes.first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat) else {
                publishZoom(device, force: true)
                publish {
                    $0.isCapturing = false
                    $0.lastErrorMessage = CameraError.unsupportedFormat.localizedDescription
                }
                return
            }
            settings = AVCapturePhotoSettings(rawPixelFormatType: liveProRAW)
        case .raw:
            let connectionUnscaled = (photoConnection?.videoScaleAndCropFactor ?? 1.0) == 1.0
            guard let liveBayer = liveRawTypes.first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat),
                  abs(device.videoZoomFactor - 1.0) < 0.001,
                  connectionUnscaled else {
                publishZoom(device, force: true)
                publish {
                    $0.isCapturing = false
                    $0.lastErrorMessage = CameraError.unsupportedFormat.localizedDescription
                }
                return
            }
            settings = AVCapturePhotoSettings(rawPixelFormatType: liveBayer)
        }

        let flash: AVCaptureDevice.FlashMode = switch shot.flash {
        case .off: .off
        case .auto: .auto
        case .on: .on
        }
        if photoOutput.supportedFlashModes.contains(flash) {
            settings.flashMode = flash
        }
        if let safeDims = Self.safeCapturePhotoDimensions(
            for: device.activeFormat,
            limit: photoOutput.maxPhotoDimensions
        ) {
            settings.maxPhotoDimensions = safeDims
        }
        if shot.format == .raw {
            // Required by AVFoundation Bayer RAW rules.
            settings.photoQualityPrioritization = .speed
        } else if device.exposureMode == .custom || device.exposureMode == .locked {
            settings.photoQualityPrioritization = .speed
        } else {
            settings.photoQualityPrioritization = minPrioritization(.balanced, photoOutput.maxPhotoQualityPrioritization)
        }

        let aperture = Double(device.lensAperture)
        let shutter = device.exposureDuration.seconds
        let iso = Int(device.iso.rounded())
        let bias = Double(device.exposureTargetBias)
        let lens = device.localizedName
        let uniqueID = settings.uniqueID

        let zoomControl = session.controls.first { $0 is AVCaptureSystemZoomSlider }
        if shot.format == .raw { zoomControl?.isEnabled = false }

        let delegate = PhotoDelegate { [weak self] result in
            guard let self else { return }
            self.sessionQueue.async { [self] in
                self.activePhotoDelegates.removeValue(forKey: uniqueID)
                if shot.format == .raw {
                    self.session.controls.first { $0 is AVCaptureSystemZoomSlider }?.isEnabled = true
                }
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                do {
                    let data = try result.get()
                    // AppState assigns the roll's sequential filename on receipt.
                    let metadata = EXIFExtractor.extractMetadata(
                        from: data,
                        filename: "",
                        format: shot.format,
                        aspectRatio: shot.ratio,
                        fallbackFocalLength35mm: shot.focalLength,
                        fallbackAperture: aperture,
                        fallbackShutterSeconds: shutter,
                        fallbackISO: iso,
                        fallbackEVBias: bias,
                        fallbackLensName: lens,
                        fallbackDeviceModel: shot.model
                    )
                    guard let image = FilmPipeline.loadCIImage(from: data, isRAW: shot.format.isRaw),
                          let rendered = pipeline.renderCGImage(
                              from: image,
                              parameters: shot.recipe.parameters,
                              aspectRatio: shot.ratio
                          ) else {
                        throw CameraError.processingFailed
                    }
                    let payload = CapturedPhotoPayload(
                        originalData: data,
                        displayCGImage: rendered,
                        metadata: metadata,
                        recipe: shot.recipe
                    )
                    publish {
                        $0.isCapturing = false
                        $0.onPhotoCaptured?(payload)
                    }
                } catch {
                    publish {
                        $0.isCapturing = false
                        $0.lastErrorMessage = error.localizedDescription
                    }
                }
            }
        }
        activePhotoDelegates[uniqueID] = delegate
        photoOutput.capturePhoto(with: settings, delegate: delegate)
    }

    private func minPrioritization(
        _ a: AVCapturePhotoOutput.QualityPrioritization,
        _ b: AVCapturePhotoOutput.QualityPrioritization
    ) -> AVCapturePhotoOutput.QualityPrioritization {
        a.rawValue <= b.rawValue ? a : b
    }
}

// Each request asks for one photo resource. Guarantees the completion closure fires
// exactly once across success, error, cancellation, or premature deallocation so
// `CameraEngine.isCapturing` can never deadlock.
private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let completion: @Sendable (Result<Data, Error>) -> Void
    private var result: Result<Data, Error> = .failure(CameraError.processingFailed)
    private var hasCompleted = false

    init(completion: @escaping @Sendable (Result<Data, Error>) -> Void) {
        self.completion = completion
    }

    deinit {
        finishIfNeeded(.failure(CameraError.processingFailed))
    }

    func cancelSilently() {
        lock.withLock {
            hasCompleted = true
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        lock.withLock {
            if let error {
                result = .failure(error)
            } else if let data = photo.fileDataRepresentation() {
                result = .success(data)
            } else {
                result = .failure(CameraError.processingFailed)
            }
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let finalResult: Result<Data, Error> = lock.withLock {
            error.map { .failure($0) } ?? result
        }
        finishIfNeeded(finalResult)
    }

    private func finishIfNeeded(_ finalResult: Result<Data, Error>) {
        let shouldFire = lock.withLock {
            if hasCompleted { return false }
            hasCompleted = true
            return true
        }
        if shouldFire {
            completion(finalResult)
        }
    }
}
