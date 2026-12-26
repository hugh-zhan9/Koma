import SwiftUI
import KomaCore

/// Tactile, procedurally rendered 35mm film canister inspired by analog film rolls.
/// Scales crisply from mini shutter buttons (34pt) to gallery shelf cards (98pt) and hero views (130pt).
struct FilmCanisterView: View {
    let recipe: FilmRecipe
    var height: CGFloat = 96
    var showFavoriteStar: Bool = false
    var showShadow: Bool = true
    var isSelected: Bool = false

    private var bodyWidth: CGFloat { height * 0.56 }
    private var bodyHeight: CGFloat { height * 0.80 }
    private var spoolWidth: CGFloat { bodyWidth * 0.44 }
    private var spoolHeight: CGFloat { height * 0.13 }
    private var capHeight: CGFloat { max(4, height * 0.055) }
    private var lipWidth: CGFloat { max(3.5, bodyWidth * 0.11) }
    private var isCompact: Bool { height < 58 }

    private var primaryColor: Color { Color(hex: recipe.canister.bodyPrimaryHex) }
    private var secondaryColor: Color { Color(hex: recipe.canister.bodySecondaryHex) }
    private var accentColor: Color { Color(hex: recipe.canister.accentHex) }
    private var labelTextColor: Color { Color(hex: recipe.canister.labelTextHex) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                // Top protruding spool spindle
                ZStack {
                    RoundedRectangle(cornerRadius: max(1.5, spoolHeight * 0.22))
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(hex: "#363634"),
                                    Color(hex: "#161615"),
                                    Color(hex: "#2C2C2A"),
                                    Color(hex: "#0E0E0D"),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: spoolWidth * 0.18)
                        .offset(x: -spoolWidth * 0.20)
                }
                .frame(width: spoolWidth, height: spoolHeight)

                // Cylinder body + right felt film slit lip
                ZStack(alignment: .trailing) {
                    // Right-side black velvet film exit lip
                    RoundedRectangle(cornerRadius: max(1.5, lipWidth * 0.35))
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#1F1F1E"), Color(hex: "#0A0A0A")],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: lipWidth, height: bodyHeight * 0.84)
                        .offset(x: lipWidth * 0.58)

                    // Main metallic canister cylinder
                    VStack(spacing: 0) {
                        metallicCap(isTop: true)

                        ZStack {
                            labelPattern
                            if !isCompact {
                                labelTypography
                            } else {
                                Text(recipe.shortCode)
                                    .font(KomaFont.mono(max(8, height * 0.20), weight: .bold))
                                    .foregroundStyle(labelTextColor)
                            }
                            cylindricalLightingOverlay
                        }
                        .frame(width: bodyWidth, height: bodyHeight - capHeight * 2)
                        .clipped()

                        metallicCap(isTop: false)
                    }
                    .frame(width: bodyWidth, height: bodyHeight)
                    .clipShape(RoundedRectangle(cornerRadius: max(2.5, bodyWidth * 0.08)))
                    .overlay(
                        RoundedRectangle(cornerRadius: max(2.5, bodyWidth * 0.08))
                            .strokeBorder(
                                isSelected ? Color(hex: "#C69536") : Color.black.opacity(0.12),
                                lineWidth: isSelected ? 1.5 : 0.6
                            )
                    )
                }
            }
            .padding(.trailing, lipWidth * 0.6)
            .background(alignment: .bottom) {
                if showShadow {
                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [Color.black.opacity(0.20), Color.black.opacity(0.0)],
                                center: .center,
                                startRadius: 1,
                                endRadius: bodyWidth * 0.7
                            )
                        )
                        .frame(width: bodyWidth * 1.15, height: max(6, height * 0.12))
                        .offset(x: -lipWidth * 0.2, y: max(3, height * 0.04))
                }
            }

            if showFavoriteStar && recipe.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: max(10, height * 0.13)))
                    .foregroundStyle(Color(hex: "#C69536"))
                    .offset(x: 10, y: 2)
            }
        }
        .frame(height: height)
    }

    private func metallicCap(isTop: Bool) -> some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        Color(hex: "#8A8B8E"),
                        Color(hex: "#D7D8DA"),
                        Color(hex: "#9B9C9F"),
                        Color(hex: "#58595C"),
                        Color(hex: "#3E3F42"),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: capHeight)
            .overlay(alignment: isTop ? .bottom : .top) {
                Rectangle()
                    .fill(Color.black.opacity(0.32))
                    .frame(height: 0.7)
            }
    }

    @ViewBuilder
    private var labelPattern: some View {
        switch recipe.canister.stripeStyle {
        case .classicBand:
            VStack(spacing: 0) {
                primaryColor.frame(height: (bodyHeight - capHeight * 2) * 0.18)
                accentColor.frame(height: max(2, height * 0.03))
                secondaryColor
                accentColor.frame(height: max(2, height * 0.025))
                primaryColor.frame(height: (bodyHeight - capHeight * 2) * 0.22)
            }
        case .multiStripe:
            VStack(spacing: 0) {
                primaryColor.frame(height: (bodyHeight - capHeight * 2) * 0.11)
                accentColor.opacity(0.85).frame(height: (bodyHeight - capHeight * 2) * 0.09)
                primaryColor.opacity(0.70).frame(height: (bodyHeight - capHeight * 2) * 0.09)
                secondaryColor
                primaryColor.frame(height: (bodyHeight - capHeight * 2) * 0.14)
            }
        case .splitBlock:
            VStack(spacing: 0) {
                secondaryColor.frame(height: (bodyHeight - capHeight * 2) * 0.48)
                accentColor.frame(height: max(2.5, height * 0.035))
                primaryColor
            }
        case .minimalDark:
            ZStack {
                primaryColor
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle()
                        .fill(accentColor)
                        .frame(height: max(2, height * 0.028))
                    Rectangle()
                        .fill(secondaryColor.opacity(0.14))
                        .frame(height: (bodyHeight - capHeight * 2) * 0.26)
                }
            }
        }
    }

    private var labelTypography: some View {
        let isoFontSize = max(11, height * 0.155)
        let microFontSize = max(5.2, height * 0.056)
        let topTextColor: Color = (recipe.canister.stripeStyle == .minimalDark) ? labelTextColor : labelTextColor

        return VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: height * 0.14)
            HStack(alignment: .top, spacing: 2) {
                Text(recipe.isoLabel)
                    .font(KomaFont.mono(isoFontSize, weight: .bold))
                    .foregroundStyle(topTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 1)
                VStack(spacing: 0) {
                    Text("\(recipe.exposures)")
                        .font(KomaFont.mono(microFontSize * 1.15, weight: .bold))
                    Text("EXP")
                        .font(KomaFont.mono(microFontSize * 0.85, weight: .medium))
                }
                .foregroundStyle(topTextColor.opacity(0.85))
                .padding(.horizontal, 2)
                .padding(.vertical, 1)
                .overlay(
                    Rectangle()
                        .strokeBorder(topTextColor.opacity(0.45), lineWidth: 0.6)
                )
            }
            .padding(.horizontal, max(4, bodyWidth * 0.10))

            Spacer(minLength: 2)

            // Micro technical legend & mini DX barcode
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.parameters.isMonochrome ? "35mm B&W" : "35mm C-41")
                    .font(KomaFont.mono(microFontSize, weight: .semibold))
                    .foregroundStyle(
                        recipe.canister.stripeStyle == .splitBlock || recipe.canister.stripeStyle == .minimalDark
                            ? Color.white.opacity(0.82)
                            : labelTextColor.opacity(0.70)
                    )
                    .lineLimit(1)

                HStack(spacing: 1.2) {
                    ForEach(Array([2.0, 1.0, 2.5, 1.0, 1.5, 2.0, 1.0, 2.2, 1.0].enumerated()), id: \.offset) { _, w in
                        Rectangle()
                            .fill(
                                (recipe.canister.stripeStyle == .splitBlock || recipe.canister.stripeStyle == .minimalDark)
                                    ? Color.white.opacity(0.55)
                                    : labelTextColor.opacity(0.55)
                            )
                            .frame(width: w * (height / 100.0), height: max(4, height * 0.07))
                    }
                }
            }
            .padding(.horizontal, max(4, bodyWidth * 0.10))
            .padding(.bottom, max(5, height * 0.08))
        }
    }

    private var cylindricalLightingOverlay: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.24), location: 0.0),
                .init(color: Color.white.opacity(0.18), location: 0.18),
                .init(color: Color.white.opacity(0.28), location: 0.28),
                .init(color: Color.clear, location: 0.50),
                .init(color: Color.black.opacity(0.14), location: 0.80),
                .init(color: Color.black.opacity(0.34), location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .allowsHitTesting(false)
    }
}
