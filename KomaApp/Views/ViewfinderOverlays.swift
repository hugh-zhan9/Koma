import SwiftUI

/// Rule-of-thirds editorial viewfinder grid.
struct RuleOfThirdsGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(Color.white.opacity(0.24), lineWidth: 0.6)
        }
        .allowsHitTesting(false)
    }
}

/// Tactile horizon spirit-level bar centered inside the viewfinder.
struct HorizonLevelOverlay: View {
    let rollAngleDegrees: Double
    let isLevel: Bool

    var body: some View {
        ZStack {
            // Fixed subtle outer horizon reference ticks
            HStack(spacing: 46) {
                Rectangle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 14, height: 1)
                Rectangle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 14, height: 1)
            }

            // Rotating live horizon bar
            Rectangle()
                .fill(isLevel ? Color(hex: "#DFA93C") : Color.white.opacity(0.85))
                .frame(width: isLevel ? 44 : 34, height: isLevel ? 1.8 : 1.1)
                .rotationEffect(.degrees(-rollAngleDegrees))
                .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.8), value: rollAngleDegrees)
        }
        .allowsHitTesting(false)
    }
}

/// Tap-to-focus & metering reticle with corner precision box, AE/AF lock badge,
/// and sleek vertical amber sun + EV bias gauge positioned right beside the reticle.
struct FocusReticleOverlay: View {
    let normalizedPoint: CGPoint
    let isLocked: Bool
    var evBias: Float = 0
    var minEV: Float = -3
    var maxEV: Float = 3
    var isDraggingEV: Bool = false
    var hudRotationDegrees: Double = 0

    private var clampedRange: (low: Float, high: Float) {
        let low = max(minEV, -3.0)
        let high = min(maxEV, 3.0)
        return (low, max(high, low + 0.2))
    }

    /// 0.0 at bottom (minEV) ... 1.0 at top (maxEV)
    private var normalizedEV: CGFloat {
        let range = clampedRange
        let fraction = (evBias - range.low) / (range.high - range.low)
        return CGFloat(min(max(fraction, 0), 1))
    }

    private var formattedEV: String {
        if abs(evBias) < 0.05 { return "0.0" }
        return String(format: "%+.1f", evBias)
    }

    private var showEVTrack: Bool {
        isDraggingEV || abs(evBias) >= 0.05
    }

    var body: some View {
        GeometryReader { geo in
            let x = normalizedPoint.x * geo.size.width
            let y = normalizedPoint.y * geo.size.height
            let placeSliderOnLeft = normalizedPoint.x > 0.72
            let accent = (isLocked || isDraggingEV) ? Color(hex: "#DFA93C") : Color.white

            let boxSize: CGFloat = 58
            let trackHeight: CGFloat = 78
            let sunOffsetY = (0.5 - normalizedEV) * (trackHeight - 16)

            let clampedX = min(max(x, placeSliderOnLeft ? 74 : 42), geo.size.width - (placeSliderOnLeft ? 42 : 74))
            let clampedY = min(max(y, 50), geo.size.height - 54)

            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    if placeSliderOnLeft {
                        evGaugeColumn(trackHeight: trackHeight, sunOffsetY: sunOffsetY)
                    }

                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(accent, lineWidth: isLocked ? 1.5 : 1.15)
                            .frame(width: boxSize, height: boxSize)
                            .shadow(color: .black.opacity(0.35), radius: 3)

                        // Subtle inner midpoint crosshair ticks
                        Group {
                            Rectangle().frame(width: 4, height: 1).offset(x: -boxSize / 2 + 2)
                            Rectangle().frame(width: 4, height: 1).offset(x: boxSize / 2 - 2)
                            Rectangle().frame(width: 1, height: 4).offset(y: -boxSize / 2 + 2)
                            Rectangle().frame(width: 1, height: 4).offset(y: boxSize / 2 - 2)
                        }
                        .foregroundStyle(accent.opacity(0.85))

                        Circle()
                            .fill(accent)
                            .frame(width: 4, height: 4)
                    }

                    if !placeSliderOnLeft {
                        evGaugeColumn(trackHeight: trackHeight, sunOffsetY: sunOffsetY)
                    }
                }

                if isLocked {
                    Text("AE/AF LOCK")
                        .font(KomaFont.mono(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color(hex: "#DFA93C")))
                }
            }
            .position(x: clampedX, y: clampedY)
            .transition(.scale(scale: 1.18).combined(with: .opacity))
        }
        .allowsHitTesting(false)
    }

    private func evGaugeColumn(trackHeight: CGFloat, sunOffsetY: CGFloat) -> some View {
        let amber = Color(hex: "#DFA93C")
        return VStack(spacing: 4) {
            ZStack {
                if showEVTrack {
                    // Vertical EV track hairline
                    Capsule()
                        .fill(Color.white.opacity(0.34))
                        .frame(width: 1.5, height: trackHeight)

                    // Center 0.0 EV tick notch
                    Rectangle()
                        .fill(Color.white.opacity(0.7))
                        .frame(width: 5, height: 1)

                    // Active fill from center to current EV
                    let fillHeight = abs(sunOffsetY)
                    Capsule()
                        .fill(amber)
                        .frame(width: 2.0, height: fillHeight)
                        .offset(y: sunOffsetY / 2)
                }

                Image(systemName: "sun.max.fill")
                    .font(.system(size: isDraggingEV ? 15 : 13, weight: .semibold))
                    .foregroundStyle(amber)
                    .shadow(color: .black.opacity(0.55), radius: 2.5)
                    .offset(y: showEVTrack ? sunOffsetY : 0)
            }
            .frame(width: 22, height: showEVTrack ? trackHeight : 22)

            if showEVTrack {
                Text("\(formattedEV)EV")
                    .font(KomaFont.mono(8.5, weight: .bold))
                    .foregroundStyle(isDraggingEV ? Color.black : amber)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(isDraggingEV ? amber : Color.black.opacity(0.62))
                    )
                    .rotationEffect(.degrees(hudRotationDegrees))
                    .animation(.spring(response: 0.30, dampingFraction: 0.82), value: hudRotationDegrees)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isDraggingEV)
    }
}

/// Compact floating EV bias indicator shown when dragging vertically without a focus box active.
struct FloatingEVDragPill: View {
    let evBias: Float
    let hudRotationDegrees: Double

    private var formattedEV: String {
        if abs(evBias) < 0.05 { return "0.0 EV" }
        return String(format: "%+.1f EV", evBias)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: "#DFA93C"))
            Text(formattedEV)
                .font(KomaFont.mono(12, weight: .bold))
                .foregroundStyle(Color.white)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.68)))
        .overlay(Capsule().strokeBorder(Color(hex: "#DFA93C").opacity(0.6), lineWidth: 0.9))
        .rotationEffect(.degrees(hudRotationDegrees))
        .allowsHitTesting(false)
    }
}

/// Editorial minimalist line-art standby/permission state inspired by IMG_9370.JPG.
struct CameraStandbyView: View {
    let state: CameraAuthorizationState
    let palette: KomaPalette
    let onRequestPermission: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            // Minimalist vector camera lens & shutter cable line art
            ZStack {
                Circle()
                    .strokeBorder(palette.inkPrimary, lineWidth: 1.4)
                    .frame(width: 82, height: 82)
                Circle()
                    .strokeBorder(palette.inkSecondary.opacity(0.6), lineWidth: 1.0)
                    .frame(width: 54, height: 54)
                Circle()
                    .strokeBorder(palette.inkPrimary, lineWidth: 1.2)
                    .frame(width: 24, height: 24)
                Circle()
                    .fill(palette.amberAccent)
                    .frame(width: 6, height: 6)
                    .offset(x: 30, y: -30)
            }

            VStack(spacing: 10) {
                Text(headline)
                    .font(KomaFont.mono(12, weight: .medium))
                    .tracking(2.2)
                    .foregroundStyle(palette.inkSecondary)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("01")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkTertiary)
                        Text("METAL PIPELINE")
                            .font(KomaFont.mono(12, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("/ 60FPS LUT")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    HStack(spacing: 10) {
                        Text("02")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkTertiary)
                        Text("MANUAL DECK")
                            .font(KomaFont.mono(12, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("/ RAW · HEIF")
                            .font(KomaFont.mono(11.5))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .padding(.top, 4)
            }

            if state == .notDetermined {
                Button(action: onRequestPermission) {
                    Text("启用相机")
                        .font(KomaFont.sans(14, weight: .semibold))
                        .foregroundStyle(palette.primaryPillText)
                        .padding(.horizontal, 34)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(palette.primaryPillFill))
                }
                .buttonStyle(.plain)
            } else if state == .denied || state == .restricted {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("前往系统设置开启权限")
                        .font(KomaFont.sans(14, weight: .semibold))
                        .foregroundStyle(palette.primaryPillText)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(palette.primaryPillFill))
                }
                .buttonStyle(.plain)
            } else {
                Text("请在配备摄像头的 iPhone 真机上拍摄")
                    .font(KomaFont.mono(11))
                    .foregroundStyle(palette.inkSecondary)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surfaceElevated)
    }

    private var headline: String {
        switch state {
        case .notDetermined: return "OPTICAL SENSOR · STANDBY"
        case .denied, .restricted: return "CAMERA ACCESS · REQUIRED"
        case .unavailable: return "CAMERA SENSOR · UNAVAILABLE"
        case .authorized: return "OPTICAL SENSOR · STARTING"
        }
    }
}
