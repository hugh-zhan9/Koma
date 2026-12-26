import SwiftUI
import KomaCore

/// Compact, refined RGB + Luminance live histogram instrument overlay with highlight/shadow clipping indicators.
struct HistogramView: View {
    let data: HistogramData
    var width: CGFloat = 96
    var height: CGFloat = 34
    var showClippingIndicators: Bool = true

    private var isHighlightClipping: Bool {
        data.clippedHighlightRatio > 0.02
    }

    private var isSevereHighlightClipping: Bool {
        data.clippedHighlightRatio > 0.08
    }

    private var isShadowClipping: Bool {
        data.clippedShadowRatio > 0.06
    }

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { context, size in
                // Subtle technical quarter-zone grid guides
                var grid = Path()
                for fraction in [0.25, 0.5, 0.75] {
                    let x = size.width * fraction
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                }
                context.stroke(grid, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)

                guard !data.bins.isEmpty else { return }

                drawChannel(context: context, size: size, bins: data.redBins, color: Color(hex: "#E45D53").opacity(0.60), filled: false)
                drawChannel(context: context, size: size, bins: data.greenBins, color: Color(hex: "#67BA7A").opacity(0.60), filled: false)
                drawChannel(context: context, size: size, bins: data.blueBins, color: Color(hex: "#5B9CE6").opacity(0.60), filled: false)
                drawChannel(context: context, size: size, bins: data.bins, color: Color.white.opacity(0.32), filled: true)
            }
            .frame(width: width, height: height)

            if showClippingIndicators && (isHighlightClipping || isShadowClipping) {
                HStack {
                    if isShadowClipping {
                        Circle()
                            .fill(Color(hex: "#6FA6E8"))
                            .frame(width: 5, height: 5)
                            .shadow(color: Color(hex: "#6FA6E8").opacity(0.75), radius: 2.5)
                    }
                    Spacer(minLength: 0)
                    if isHighlightClipping {
                        let dotColor = isSevereHighlightClipping ? Color(hex: "#E45D53") : Color(hex: "#DFA93C")
                        Circle()
                            .fill(dotColor)
                            .frame(width: 5.5, height: 5.5)
                            .shadow(color: dotColor.opacity(0.85), radius: 3)
                    }
                }
                .padding(.top, 1)
                .padding(.horizontal, 1)
                .animation(.easeInOut(duration: 0.16), value: isHighlightClipping)
                .animation(.easeInOut(duration: 0.16), value: isSevereHighlightClipping)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.50))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    showClippingIndicators && isHighlightClipping
                        ? (isSevereHighlightClipping ? Color(hex: "#E45D53").opacity(0.55) : Color(hex: "#DFA93C").opacity(0.45))
                        : Color.white.opacity(0.18),
                    lineWidth: 0.7
                )
        )
    }

    private func drawChannel(context: GraphicsContext, size: CGSize, bins: [Float], color: Color, filled: Bool) {
        guard bins.count > 1 else { return }
        var path = Path()
        let stepX = size.width / CGFloat(bins.count - 1)

        if filled {
            path.move(to: CGPoint(x: 0, y: size.height))
        }
        for (index, rawValue) in bins.enumerated() {
            let x = CGFloat(index) * stepX
            let clamped = CGFloat(min(max(rawValue, 0), 1))
            let y = size.height - (clamped * size.height * 0.90)
            if index == 0 && !filled {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if filled {
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(color))
        } else {
            context.stroke(path, with: .color(color), lineWidth: 1.0)
        }
    }
}
