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
                    // 启动自动直进主源一（失败自动依次回退备用一/备用二）
                    await appState.bootstrapDefaultSourceIfNeeded()
                    await appState.checkForUpdatesIfNeeded()
                }
        }
    }
}
