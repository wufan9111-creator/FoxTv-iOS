import SwiftUI

@main
struct FoxTvApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .preferredColorScheme(.dark)
                .task {
                    await appState.checkForUpdatesIfNeeded()
                }
        }
    }
}
