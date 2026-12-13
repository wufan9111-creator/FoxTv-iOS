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
                    // 若尚未加载过猫源站点且 NodeMobile 就绪，启动时自动拉取默认主力订阅（唐三主用源二（一））
                    if CatPawOpenRuntime.isAvailable,
                       !appState.config.sites.contains(where: { $0.capability == .catPawOpen }) {
                        await appState.importConfig(from: appState.configURL)
                    }
                    await appState.checkForUpdatesIfNeeded()
                }
        }
    }
}
