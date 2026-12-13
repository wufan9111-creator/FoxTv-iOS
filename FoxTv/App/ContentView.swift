import SwiftUI

enum MainTab: Hashable {
    case home
    case shortDrama
    case live
    case profile
}

/// iBox 风格 4-Tab 底部导航：首页 / 短剧 / 直播 / 我的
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

            ShortDramaView()
                .tabItem {
                    Label("短剧", systemImage: "play.rectangle.on.rectangle")
                }
                .tag(MainTab.shortDrama)

            LiveView()
                .tabItem {
                    Label("直播", systemImage: "tv")
                }
                .tag(MainTab.live)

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
