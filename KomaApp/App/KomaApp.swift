import SwiftUI

@main
struct KomaApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootTabView(appState: appState)
                .preferredColorScheme(appState.appearance.colorScheme)
        }
    }
}
