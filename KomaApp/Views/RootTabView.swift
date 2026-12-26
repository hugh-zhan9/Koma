import SwiftUI

struct RootTabView: View {
    @Bindable var appState: AppState
    @State private var isTabBarHidden: Bool = false

    var body: some View {
        let palette = appState.palette

        ZStack(alignment: .bottom) {
            palette.canvas
                .ignoresSafeArea()

            Group {
                switch appState.selectedTab {
                case .shoot:
                    ShootView(appState: appState)
                case .style:
                    StyleLibraryView(appState: appState)
                case .roll:
                    RollGalleryView(
                        appState: appState,
                        isTabBarHidden: $isTabBarHidden
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isTabBarHidden {
                floatingPillTabBar(palette: palette)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let toast = appState.toastMessage {
                VStack {
                    Text(toast)
                        .font(KomaFont.mono(12, weight: .medium))
                        .foregroundStyle(palette.primaryPillText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(palette.primaryPillFill)
                                .shadow(color: palette.shadow, radius: 12, x: 0, y: 4)
                        )
                        .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(99)
            }
        }
        .onChange(of: appState.selectedTab) { _, newTab in
            if newTab != .roll && isTabBarHidden {
                isTabBarHidden = false
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: appState.selectedTab)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: isTabBarHidden)
    }

    private func floatingPillTabBar(palette: KomaPalette) -> some View {
        HStack(spacing: 4) {
            ForEach(KomaTab.allCases) { tab in
                let isSelected = appState.selectedTab == tab
                let activeFill: Color = {
                    switch tab {
                    case .shoot: return palette.terracottaActivePill
                    case .style: return palette.sandActivePill
                    case .roll: return palette.surfaceMuted
                    }
                }()
                let activeInk: Color = {
                    switch tab {
                    case .shoot: return palette.terracottaActiveInk
                    case .style: return palette.sandActiveInk
                    case .roll: return palette.inkPrimary
                    }
                }()

                Button {
                    if appState.selectedTab != tab {
                        UISelectionFeedbackGenerator().selectionChanged()
                        appState.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                        Text(tab.rawValue)
                            .font(KomaFont.mono(11.5, weight: isSelected ? .semibold : .medium))
                            .tracking(0.9)
                    }
                    .foregroundStyle(isSelected ? activeInk : palette.inkSecondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(isSelected ? activeFill : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(
            Capsule()
                .fill(palette.floatingBarBackground)
                .shadow(color: palette.shadow, radius: 18, x: 0, y: 6)
        )
        .overlay(
            Capsule()
                .strokeBorder(palette.hairline, lineWidth: 0.8)
        )
    }
}
