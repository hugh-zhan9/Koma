import AVKit
import CoreImage
import KomaCore
import MetalKit
import SwiftUI
import UIKit

private final class PreviewMTKView: MTKView {
    var onWindowLayerChanged: ((CALayer?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowLayerChanged?(window != nil ? layer : nil)
    }
}

final class MetalPreviewFrameBridge: @unchecked Sendable {
    private struct PreviewGeometry: Sendable {
        var uncroppedSize: CGSize
        var cropOriginInUncropped: CGPoint // top-left origin in uncropped upright preview pixels
        var cropSize: CGSize
        var viewBoundsSize: CGSize
        var sensorRotationAngle: CGFloat // CW quarter turn `{0, 90, 180, 270}` applied from raw sensor to upright preview
        var isSensorMirrored: Bool
        var hasValidOrientation: Bool
        var hasValidFrame: Bool

        static let initial = PreviewGeometry(
            uncroppedSize: CGSize(width: 3, height: 4),
            cropOriginInUncropped: .zero,
            cropSize: CGSize(width: 3, height: 4),
            viewBoundsSize: .zero,
            sensorRotationAngle: 90,
            isSensorMirrored: false,
            hasValidOrientation: false,
            hasValidFrame: false
        )
    }

    let device: MTLDevice
    let ciContext: CIContext
    private let commandQueue: MTLCommandQueue
    private let colorSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)!
    @MainActor weak var view: MTKView?
    @MainActor var onPreviewLayerChanged: ((CALayer?) -> Void)?
    @MainActor var attachedPreviewLayer: CALayer? {
        guard let view, view.window != nil else { return nil }
        return view.layer
    }

    private let lock = NSLock()
    private var latestFrame: CIImage?
    private var isDrawScheduled = false
    private var geometry = PreviewGeometry.initial

    init() {
        // Metal is a required device capability for Koma.
        device = MTLCreateSystemDefaultDevice()!
        commandQueue = device.makeCommandQueue()!
        ciContext = CIContext(mtlDevice: device, options: [
            .workingColorSpace: colorSpace,
            .cacheIntermediates: false
        ])
    }

    func submit(frame: CIImage, uncroppedExtent: CGRect? = nil) {
        let shouldSchedule = lock.withLock {
            latestFrame = frame
            let cropped = frame.extent
            if cropped.width > 0, cropped.height > 0 {
                let uncropped = uncroppedExtent.flatMap { ($0.width > 0 && $0.height > 0) ? $0 : nil } ?? cropped
                geometry.uncroppedSize = uncropped.size
                geometry.cropSize = cropped.size
                // Convert CoreImage bottom-left crop rect into top-left UIKit pixel offsets.
                geometry.cropOriginInUncropped = CGPoint(
                    x: cropped.minX - uncropped.minX,
                    y: uncropped.maxY - cropped.maxY
                )
                geometry.hasValidFrame = true
            }
            if isDrawScheduled { return false }
            isDrawScheduled = true
            return true
        }
        guard shouldSchedule else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.isDrawScheduled = false }
            guard UIApplication.shared.applicationState != .background,
                  let view = self.view,
                  view.window != nil else {
                self.lock.withLock { self.latestFrame = nil }
                return
            }
            view.draw()
        }
    }

    func reset() {
        lock.withLock {
            latestFrame = nil
            isDrawScheduled = false
            geometry.hasValidFrame = false
        }
    }

    func updateViewBoundsSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        lock.withLock {
            geometry.viewBoundsSize = size
        }
    }

    func updateSensorOrientation(rotationAngle: CGFloat, isMirrored: Bool) {
        let normalized = CaptureOrientation.normalizeQuarterTurn(rotationAngle)
        lock.withLock {
            geometry.sensorRotationAngle = normalized
            geometry.isSensorMirrored = isMirrored
            geometry.hasValidOrientation = true
        }
    }

    /// Maps a normalized tap point `[0, 1] x [0, 1]` in `MTKView.bounds` (top-left origin)
    /// through aspect-fill preview geometry, aspect-ratio cropping, mirroring, and the active
    /// sensor rotation angle into AVFoundation's native sensor `focusPointOfInterest` /
    /// `exposurePointOfInterest` coordinate space.
    func sensorPointOfInterest(
        forViewNormalizedPoint point: CGPoint,
        isFrontCamera: Bool,
        fallbackAspectRatio: AspectRatio
    ) -> CGPoint {
        let nx = min(1, max(0, point.x))
        let ny = min(1, max(0, point.y))
        let geo = lock.withLock { geometry }

        let px: CGFloat
        let py: CGFloat

        if geo.hasValidFrame,
           geo.uncroppedSize.width > 0, geo.uncroppedSize.height > 0,
           geo.cropSize.width > 0, geo.cropSize.height > 0 {
            let u: CGFloat
            let v: CGFloat
            if geo.viewBoundsSize.width > 0, geo.viewBoundsSize.height > 0 {
                let scale = max(
                    geo.viewBoundsSize.width / geo.cropSize.width,
                    geo.viewBoundsSize.height / geo.cropSize.height
                )
                let drawnW = geo.cropSize.width * scale
                let drawnH = geo.cropSize.height * scale
                let originX = (geo.viewBoundsSize.width - drawnW) / 2
                let originY = (geo.viewBoundsSize.height - drawnH) / 2
                u = min(1, max(0, (nx * geo.viewBoundsSize.width - originX) / drawnW))
                v = min(1, max(0, (ny * geo.viewBoundsSize.height - originY) / drawnH))
            } else {
                u = nx
                v = ny
            }

            px = min(1, max(0, (geo.cropOriginInUncropped.x + u * geo.cropSize.width) / geo.uncroppedSize.width))
            py = min(1, max(0, (geo.cropOriginInUncropped.y + v * geo.cropSize.height) / geo.uncroppedSize.height))
        } else {
            let ratio = fallbackAspectRatio.portraitWidthToHeight
            px = min(1, max(0, 0.5 + (nx - 0.5) * min(1, ratio / 0.75)))
            py = min(1, max(0, 0.5 + (ny - 0.5) * min(1, 0.75 / ratio)))
        }

        // 1. Undo horizontal mirroring applied in upright preview space.
        let isMirrored = geo.hasValidOrientation ? geo.isSensorMirrored : isFrontCamera
        let rx = isMirrored ? (1 - px) : px
        let ry = py

        // 2. Undo the clockwise quarter-turn rotation applied from native sensor to upright preview.
        let rotation = geo.hasValidOrientation ? geo.sensorRotationAngle : 90
        let sensorPoint: CGPoint
        switch Int(rotation.rounded()) {
        case 0:
            sensorPoint = CGPoint(x: rx, y: ry)
        case 90:
            sensorPoint = CGPoint(x: ry, y: 1 - rx)
        case 180:
            sensorPoint = CGPoint(x: 1 - rx, y: 1 - ry)
        case 270:
            sensorPoint = CGPoint(x: 1 - ry, y: rx)
        default:
            sensorPoint = CGPoint(x: ry, y: 1 - rx)
        }
        return CGPoint(
            x: min(1, max(0, sensorPoint.x)),
            y: min(1, max(0, sensorPoint.y))
        )
    }

    @MainActor
    func draw(in view: MTKView) {
        guard UIApplication.shared.applicationState != .background else {
            lock.withLock { latestFrame = nil }
            return
        }
        let boundsSize = view.bounds.size
        let frame = lock.withLock {
            if boundsSize.width > 0, boundsSize.height > 0 {
                geometry.viewBoundsSize = boundsSize
            }
            defer { latestFrame = nil }
            return latestFrame
        }
        let size = view.drawableSize
        guard let frame,
              frame.extent.width > 0, frame.extent.height > 0,
              size.width > 0, size.height > 0,
              let drawable = view.currentDrawable,
              let buffer = commandQueue.makeCommandBuffer() else { return }

        let extent = frame.extent
        let scale = max(size.width / extent.width, size.height / extent.height)
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: size.width / 2 - extent.midX * scale,
            ty: size.height / 2 - extent.midY * scale
        )
        ciContext.render(
            frame.transformed(by: transform),
            to: drawable.texture,
            commandBuffer: buffer,
            bounds: CGRect(origin: .zero, size: size),
            colorSpace: colorSpace
        )
        buffer.present(drawable)
        buffer.commit()
    }
}

struct MetalPreviewView: UIViewRepresentable {
    let bridge: MetalPreviewFrameBridge
    let onTapFocus: (CGPoint) -> Void
    let onLongPressLock: (CGPoint) -> Void
    let onPinchZoomChanged: (CGFloat) -> Void
    let onPinchZoomEnded: () -> Void
    let onHardwareShutter: () -> Void
    let onVerticalEVDrag: ((CGFloat) -> Void)?
    let onVerticalEVDragEnded: (() -> Void)?
    let isHardwareShutterEnabled: Bool

    init(
        bridge: MetalPreviewFrameBridge,
        onTapFocus: @escaping (CGPoint) -> Void,
        onLongPressLock: @escaping (CGPoint) -> Void,
        onPinchZoomChanged: @escaping (CGFloat) -> Void,
        onPinchZoomEnded: @escaping () -> Void,
        onHardwareShutter: @escaping () -> Void,
        onVerticalEVDrag: ((CGFloat) -> Void)? = nil,
        onVerticalEVDragEnded: (() -> Void)? = nil,
        isHardwareShutterEnabled: Bool = true
    ) {
        self.bridge = bridge
        self.onTapFocus = onTapFocus
        self.onLongPressLock = onLongPressLock
        self.onPinchZoomChanged = onPinchZoomChanged
        self.onPinchZoomEnded = onPinchZoomEnded
        self.onHardwareShutter = onHardwareShutter
        self.onVerticalEVDrag = onVerticalEVDrag
        self.onVerticalEVDragEnded = onVerticalEVDragEnded
        self.isHardwareShutterEnabled = isHardwareShutterEnabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MTKView {
        let view = PreviewMTKView(frame: .zero, device: bridge.device)
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.presentsWithTransaction = false
        view.contentMode = .scaleAspectFill
        view.backgroundColor = .black
        view.isMultipleTouchEnabled = true

        let coordinator = context.coordinator
        view.delegate = coordinator
        bridge.view = view
        view.onWindowLayerChanged = { [weak bridge] layer in
            bridge?.onPreviewLayerChanged?(layer)
        }

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap))
        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.press))
        press.minimumPressDuration = 0.45
        tap.require(toFail: press)

        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch))
        pinch.delegate = coordinator

        let verticalPan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan))
        verticalPan.minimumNumberOfTouches = 1
        verticalPan.maximumNumberOfTouches = 1
        verticalPan.delegate = coordinator
        coordinator.verticalPanGesture = verticalPan
        coordinator.pinchGesture = pinch

        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(verticalPan)

        let interaction = AVCaptureEventInteraction { [weak coordinator] event in
            guard event.phase == .began else { return }
            MainActor.assumeIsolated {
                coordinator?.parent.onHardwareShutter()
            }
        }
        interaction.isEnabled = isHardwareShutterEnabled
        view.addInteraction(interaction)
        coordinator.eventInteraction = interaction

        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if bridge.view !== view {
            bridge.view = view
            if view.window != nil {
                bridge.onPreviewLayerChanged?(view.layer)
            }
        }
        if let previewView = view as? PreviewMTKView {
            previewView.onWindowLayerChanged = { [weak bridge] layer in
                bridge?.onPreviewLayerChanged?(layer)
            }
        }
        bridge.updateViewBoundsSize(view.bounds.size)
        coordinator.eventInteraction?.isEnabled = isHardwareShutterEnabled
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        coordinator.eventInteraction?.isEnabled = false
        if let previewView = uiView as? PreviewMTKView {
            previewView.onWindowLayerChanged = nil
        }
        if coordinator.parent.bridge.view === uiView {
            coordinator.parent.bridge.view = nil
            coordinator.parent.bridge.onPreviewLayerChanged?(nil)
        }
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate, UIGestureRecognizerDelegate {
        var parent: MetalPreviewView
        var eventInteraction: AVCaptureEventInteraction?
        weak var verticalPanGesture: UIPanGestureRecognizer?
        weak var pinchGesture: UIPinchGestureRecognizer?

        private static let pointsPerEVStop: CGFloat = 60.0

        init(_ parent: MetalPreviewView) {
            self.parent = parent
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            parent.bridge.updateViewBoundsSize(view.bounds.size)
        }

        func draw(in view: MTKView) {
            parent.bridge.draw(in: view)
        }

        private func normalizedPoint(_ gesture: UIGestureRecognizer) -> CGPoint {
            guard let view = gesture.view,
                  view.bounds.width > 0,
                  view.bounds.height > 0 else {
                return CGPoint(x: 0.5, y: 0.5)
            }
            parent.bridge.updateViewBoundsSize(view.bounds.size)
            let point = gesture.location(in: view)
            return CGPoint(
                x: min(1, max(0, point.x / view.bounds.width)),
                y: min(1, max(0, point.y / view.bounds.height))
            )
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            parent.onTapFocus(normalizedPoint(gesture))
        }

        @objc func press(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began {
                parent.onLongPressLock(normalizedPoint(gesture))
            }
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .changed:
                parent.onPinchZoomChanged(gesture.scale)
            case .ended, .cancelled, .failed:
                parent.onPinchZoomEnded()
            default:
                break
            }
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .changed:
                let translation = gesture.translation(in: view)
                gesture.setTranslation(.zero, in: view)
                let deltaEV = -translation.y / Self.pointsPerEVStop
                if abs(deltaEV) > 0.0001 {
                    parent.onVerticalEVDrag?(deltaEV)
                }
            case .ended, .cancelled, .failed:
                parent.onVerticalEVDragEnded?()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === verticalPanGesture,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return true
            }
            guard parent.onVerticalEVDrag != nil,
                  pan.numberOfTouches == 1,
                  let view = pan.view else {
                return false
            }
            let velocity = pan.velocity(in: view)
            return abs(velocity.y) > abs(velocity.x) * 1.25 && abs(velocity.y) > 20
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}
