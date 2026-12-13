import SwiftUI

/// 短剧频道（对标 iBox 底部「短剧」Tab，支持竖屏播放偏好）
struct ShortDramaView: View {
    @EnvironmentObject private var appState: AppState
    @State private var items: [VideoItem] = []
    @State private var isLoading = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                if isLoading && items.isEmpty {
                    ProgressView("正在聚合热门短剧...")
                        .frame(maxWidth: .infinity, minHeight: 260)
                } else if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "play.rectangle.on.rectangle")
                            .font(.system(size: 42))
                            .foregroundColor(.accentColor)
                        Text("暂无短剧数据")
                            .font(.headline)
                        Text("导入包含短剧站点（CMS / JS / 盘搜）的配置后自动展示")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button("刷新短剧") {
                            Task { await loadShortDramas() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink {
                                VideoDetailView(item: item)
                            } label: {
                                PosterCardView(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationTitle("短剧")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.settings.shortDramaPortrait.toggle()
                        appState.saveSettings()
                    } label: {
                        Label(
                            appState.settings.shortDramaPortrait ? "竖屏" : "自适应",
                            systemImage: appState.settings.shortDramaPortrait ? "iphone" : "rectangle.on.rectangle"
                        )
                        .font(.caption)
                    }
                }
            }
            .task {
                if items.isEmpty {
                    await loadShortDramas()
                }
            }
        }
    }

    private func loadShortDramas() async {
        isLoading = true
        let sites = appState.config?.sites ?? []
        items = await SiteEngine.aggregateSearch(keyword: "短剧", sites: sites, sortByQualityFirst: false)
        isLoading = false
    }
}
