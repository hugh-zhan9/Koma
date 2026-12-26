import SwiftUI

enum KomaShellAppearance: String, CaseIterable, Sendable {
    case galleryLight
    case darkroom

    mutating func toggle() {
        self = (self == .galleryLight) ? .darkroom : .galleryLight
    }

    var colorScheme: ColorScheme {
        self == .galleryLight ? .light : .dark
    }
}

struct KomaPalette: Sendable {
    let appearance: KomaShellAppearance

    var canvas: Color {
        appearance == .galleryLight ? Color(hex: "#F8F7F4") : Color(hex: "#0F0F0E")
    }

    var surface: Color {
        appearance == .galleryLight ? Color(hex: "#FFFFFF") : Color(hex: "#1B1B19")
    }

    var surfaceElevated: Color {
        appearance == .galleryLight ? Color(hex: "#FCFBF9") : Color(hex: "#21211E")
    }

    var surfaceMuted: Color {
        appearance == .galleryLight ? Color(hex: "#EFECE6") : Color(hex: "#252522")
    }

    var inkPrimary: Color {
        appearance == .galleryLight ? Color(hex: "#191918") : Color(hex: "#F4F3EE")
    }

    var inkSecondary: Color {
        appearance == .galleryLight ? Color(hex: "#73706A") : Color(hex: "#9B978F")
    }

    var inkTertiary: Color {
        appearance == .galleryLight ? Color(hex: "#A5A19A") : Color(hex: "#67645E")
    }

    var hairline: Color {
        appearance == .galleryLight ? Color(hex: "#E4E1DA") : Color(hex: "#2D2C29")
    }

    var primaryPillFill: Color {
        appearance == .galleryLight ? Color(hex: "#191918") : Color(hex: "#F4F3EE")
    }

    var primaryPillText: Color {
        appearance == .galleryLight ? Color(hex: "#F8F7F4") : Color(hex: "#121211")
    }

    var amberAccent: Color {
        appearance == .galleryLight ? Color(hex: "#C69536") : Color(hex: "#DBA946")
    }

    var sandActivePill: Color {
        appearance == .galleryLight ? Color(hex: "#F3EDE0") : Color(hex: "#2B251A")
    }

    var sandActiveInk: Color {
        appearance == .galleryLight ? Color(hex: "#A67C28") : Color(hex: "#E2B555")
    }

    var terracottaActivePill: Color {
        appearance == .galleryLight ? Color(hex: "#F4E8E4") : Color(hex: "#2E1F1C")
    }

    var terracottaActiveInk: Color {
        appearance == .galleryLight ? Color(hex: "#A74C38") : Color(hex: "#E2836D")
    }

    var shadow: Color {
        appearance == .galleryLight ? Color.black.opacity(0.065) : Color.black.opacity(0.38)
    }

    var floatingBarBackground: Color {
        appearance == .galleryLight ? Color(hex: "#FFFFFF").opacity(0.92) : Color(hex: "#1B1B19").opacity(0.92)
    }
}

enum KomaFont {
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func rounded(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (26, 26, 25)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

struct KomaWordmark: View {
    let palette: KomaPalette
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            Text("Ko")
                .font(.system(size: size, weight: .bold, design: .default))
                .foregroundStyle(palette.inkPrimary)
            Text("ma")
                .font(.system(size: size, weight: .light, design: .default))
                .foregroundStyle(palette.inkSecondary)
            Text("\\")
                .font(.system(size: size * 0.88, weight: .ultraLight, design: .monospaced))
                .foregroundStyle(palette.amberAccent)
                .offset(x: 1, y: -1)
        }
        .tracking(-0.6)
    }
}

struct KomaCircleButton: View {
    let systemName: String
    let palette: KomaPalette
    var size: CGFloat = 38
    var iconSize: CGFloat = 15
    var isHighlighted: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(isHighlighted ? palette.amberAccent : palette.inkPrimary)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(palette.surface)
                        .shadow(color: palette.shadow, radius: 8, x: 0, y: 3)
                )
                .overlay(
                    Circle()
                        .strokeBorder(isHighlighted ? palette.amberAccent.opacity(0.45) : palette.hairline, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }
}

struct KomaRecipeBadge: View {
    let code: String
    let palette: KomaPalette
    var isActive: Bool = false

    var body: some View {
        Text(code.uppercased())
            .font(KomaFont.mono(11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(isActive ? palette.primaryPillText : palette.inkSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(isActive ? palette.primaryPillFill : palette.surfaceMuted)
            )
            .overlay(
                Capsule()
                    .strokeBorder(isActive ? Color.clear : palette.hairline, lineWidth: 0.8)
            )
    }
}

struct KomaThemeToggleButton: View {
    @Binding var appearance: KomaShellAppearance
    let palette: KomaPalette

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                appearance.toggle()
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(palette.inkPrimary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(appearance == .galleryLight ? "切换暗房深色外观" : "切换暖白画廊外观")
    }
}

struct KomaStatusDotLabel: View {
    let text: String
    let palette: KomaPalette
    var dotColor: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor ?? palette.inkPrimary)
                .frame(width: 6, height: 6)
            Text(text)
                .font(KomaFont.mono(11.5, weight: .medium))
                .tracking(1.1)
                .foregroundStyle(palette.inkSecondary)
        }
    }
}
