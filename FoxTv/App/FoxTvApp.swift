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
                    // 首次启动且无缓存配置时，自动拉取默认配置（饭太硬）
                    if appState.config == nil {
                        await appState.importConfig(from: appState.configURL)
                    }
                    await appState.checkForUpdatesIfNeeded()
                }
        }
    }
}
