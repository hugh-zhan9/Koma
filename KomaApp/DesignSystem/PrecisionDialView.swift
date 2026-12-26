import SwiftUI

/// Tactile precision tick-wheel ruler for manual camera parameters (EV / ISO / Shutter / WB / MF).
struct PrecisionDialView: View {
    let title: String
    let valueText: String
    let normalizedValue: Double // 0.0 ... 1.0
    let isManualActive: Bool
    let palette: KomaPalette
    var tickCount: Int = 41
    let onNormalizedChange: (Double) -> Void
    let onResetAuto: () -> Void

    @State private var dragStartValue: Double?
    @State private var lastHapticTick: Int = -1

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text(title)
                        .font(KomaFont.mono(11, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(palette.inkSecondary)
                    Text(valueText)
                        .font(KomaFont.mono(12.5, weight: .bold))
                        .foregroundStyle(isManualActive ? palette.amberAccent : palette.inkPrimary)
                        .contentTransition(.numericText())
                }

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onResetAuto()
                } label: {
                    Text(isManualActive ? "AUTO" : "AUTO · ON")
                        .font(KomaFont.mono(10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(isManualActive ? palette.primaryPillText : palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isManualActive ? palette.primaryPillFill : palette.surfaceMuted)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            GeometryReader { geo in
                let width = geo.size.width
                let clamped = min(max(normalizedValue, 0), 1)
                let tickSpacing: CGFloat = 8.5
                let totalSpan = CGFloat(tickCount - 1) * tickSpacing
                let centerOffset = width / 2 - clamped * totalSpan

                ZStack {
                    Canvas { context, size in
                        for idx in 0..<tickCount {
                            let x = centerOffset + CGFloat(idx) * tickSpacing
                            guard x >= -10 && x <= size.width + 10 else { continue }
                            let isMajor = idx % 5 == 0
                            let tickHeight: CGFloat = isMajor ? 16 : 9
                            let distFromCenter = abs(x - size.width / 2)
                            let fade = max(0.14, 1.0 - (distFromCenter / (size.width * 0.52)))

                            let rect = CGRect(
                                x: x - (isMajor ? 0.75 : 0.5),
                                y: (size.height - tickHeight) / 2,
                                width: isMajor ? 1.5 : 1.0,
                                height: tickHeight
                            )
                            context.fill(
                                Path(rect),
                                with: .color(
                                    (isMajor ? palette.inkPrimary : palette.inkSecondary)
                                        .opacity(fade * (isMajor ? 0.85 : 0.55))
                                )
                            )
                        }
                    }

                    // Center warm amber needle
                    Capsule()
                        .fill(palette.amberAccent)
                        .frame(width: 2.2, height: 24)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            if dragStartValue == nil {
                                dragStartValue = clamped
                                lastHapticTick = Int((clamped * Double(tickCount - 1)).rounded())
                            }
                            let start = dragStartValue ?? clamped
                            let deltaNormalized = -Double(gesture.translation.width / max(totalSpan, 180))
                            let updated = min(max(start + deltaNormalized, 0.0), 1.0)
                            let currentTick = Int((updated * Double(tickCount - 1)).rounded())
                            if currentTick != lastHapticTick {
                                lastHapticTick = currentTick
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                            onNormalizedChange(updated)
                        }
                        .onEnded { _ in
                            dragStartValue = nil
                        }
                )
            }
            .frame(height: 30)
        }
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.surface.opacity(0.95))
                .shadow(color: palette.shadow, radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.8)
        )
    }
}
