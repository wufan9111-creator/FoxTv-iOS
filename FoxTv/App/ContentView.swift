import SwiftUI

enum MainTab: Hashable {
    case home
    case profile
}

/// 精简清爽双 Tab 底部导航：仅保留「首页」与「我的」
struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedTab: MainTab = .home

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView()
                .tabItem {
                    Label("首页", systemImage: "film.stack")
                }
                .tag(MainTab.home)

            ProfileView()
                .tabItem {
                    Label("我的", systemImage: "person.crop.circle")
                }
                .tag(MainTab.profile)
        }
        .tint(.accentColor)
        .fullScreenCover(item: $appState.activePlayback) { request in
            UnifiedPlayerView(request: request, appState: appState)
                .environmentObject(appState)
        }
    }
}
