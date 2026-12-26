import AVFoundation
import CoreMotion
import Foundation
import Observation

enum CaptureOrientation: String, CaseIterable, Sendable, Equatable, Hashable {
    case portrait
    case landscapeLeft
    case landscapeRight
    case portraitUpsideDown

    var isLandscape: Bool {
        self == .landscapeLeft || self == .landscapeRight
    }

    /// Clockwise rotation in degrees to keep HUD badges upright inside a portrait-locked UI.
    var hudRotationDegrees: Double {
        switch self {
        case .portrait: return 0
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        case .portraitUpsideDown: return 180
        }
    }

    /// Corresponding `AVCaptureVideoOrientation` (note: AVFoundation defines `landscapeRight`
    /// as USB-C/home port on the right = physical `landscapeLeft`, and vice versa).
    var avCaptureVideoOrientation: AVCaptureVideoOrientation {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    /// Normalizes any angle in degrees to an AVFoundation-supported quarter turn `{0, 90, 180, 270}`.
    static func normalizeQuarterTurn(_ angle: CGFloat) -> CGFloat {
        let snapped = (angle / 90.0).rounded() * 90.0
        var mod = snapped.truncatingRemainder(dividingBy: 360.0)
        if mod < 0 { mod += 360.0 }
        if abs(mod - 360.0) < 0.01 { mod = 0 }
        return mod
    }

    /// `AVCaptureConnection.videoRotationAngle` for horizon-level photo capture relative to a
    /// hardware-reported portrait upright angle (`portraitBaseAngle`, e.g. `90°` on legacy iPhone
    /// sensors or `0°` on iPhone 17 Center Stage front sensor).
    ///
    /// Back cameras face away from the user (`landscapeLeft` = `-90°`, `landscapeRight` = `+90°`);
    /// front cameras face toward the user (`landscapeLeft` = `+90°`, `landscapeRight` = `-90°`).
    func photoVideoRotationAngle(portraitBaseAngle: CGFloat = 90, isFrontCamera: Bool) -> CGFloat {
        let delta: CGFloat
        switch self {
        case .portrait:
            delta = 0
        case .landscapeLeft:
            delta = isFrontCamera ? 90 : -90
        case .landscapeRight:
            delta = isFrontCamera ? -90 : 90
        case .portraitUpsideDown:
            delta = 180
        }
        return Self.normalizeQuarterTurn(portraitBaseAngle + delta)
    }

    /// Algebraic inverse of `photoVideoRotationAngle(portraitBaseAngle:isFrontCamera:)`.
    /// Recovers the device's static portrait upright angle from a gravity-relative capture angle.
    func portraitBaseAngle(fromCaptureAngle captureAngle: CGFloat, isFrontCamera: Bool) -> CGFloat {
        let delta: CGFloat
        switch self {
        case .portrait:
            delta = 0
        case .landscapeLeft:
            delta = isFrontCamera ? -90 : 90
        case .landscapeRight:
            delta = isFrontCamera ? 90 : -90
        case .portraitUpsideDown:
            delta = 180
        }
        return Self.normalizeQuarterTurn(captureAngle + delta)
    }

    fileprivate var canonicalAngleDegrees: Double {
        switch self {
        case .portrait: return 0
        case .landscapeLeft: return -90
        case .landscapeRight: return 90
        case .portraitUpsideDown: return 180
        }
    }
}

@MainActor @Observable
final class MotionLevelMonitor {
    @ObservationIgnored private let manager = CMMotionManager()
    private(set) var rollAngleDegrees = 0.0
    var isLevel: Bool { abs(rollAngleDegrees) < 1.2 }
    private(set) var physicalOrientation: CaptureOrientation = .portrait
    @ObservationIgnored var onOrientationChanged: ((CaptureOrientation) -> Void)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 20
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            let xyMagnitude = hypot(gravity.x, gravity.y)
            let degrees = atan2(gravity.x, -gravity.y) * 180 / .pi

            MainActor.assumeIsolated {
                guard let self, self.manager.isDeviceMotionActive else { return }
                if xyMagnitude >= 0.25 {
                    self.rollAngleDegrees = degrees.remainder(dividingBy: 90)
                }
                // Hold the last orientation when the phone is laid nearly flat (e.g., overhead shots),
                // and require crossing 45° + 13° hysteresis before switching orientation.
                guard xyMagnitude >= 0.45 else { return }
                let deltaFromCurrent = abs(
                    (degrees - self.physicalOrientation.canonicalAngleDegrees).remainder(dividingBy: 360)
                )
                guard deltaFromCurrent > 58.0 else { return }

                let next: CaptureOrientation
                if abs(degrees) <= 45 {
                    next = .portrait
                } else if degrees < -45 && degrees >= -135 {
                    next = .landscapeLeft
                } else if degrees > 45 && degrees <= 135 {
                    next = .landscapeRight
                } else {
                    next = .portraitUpsideDown
                }

                if next != self.physicalOrientation {
                    self.physicalOrientation = next
                    self.onOrientationChanged?(next)
                }
            }
        }
    }

    func stop() {
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
    }
}
