import SwiftUI

/// iBox 风格首页：顶部搜索框 + 选源 + 扫码导入；豆瓣分类 Tab + 轮播 Banner + 海报墙（带评分）
struct HomeView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedDoubanTab: DoubanTab = .recommend
    @State private var doubanItems: [VideoItem] = []
    @State private var siteCategories: [VideoCategory] = []
    @State private var siteVideos: [VideoItem] = []
    @State private var isLoading = false

    @State private var showSitePicker = false
    @State private var showSearch = false
    @State private var showConfigImport = false
    @State private var searchPresetKeyword = ""

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topHeaderBar
                    doubanTabStrip

                    if !bannerItems.isEmpty {
                        bannerCarousel
                    }

                    // 当前站点内容（若当前选中的是 CMS / JS / 网盘站点）
                    if !siteVideos.isEmpty, let site = appState.activeSite {
                        sectionHeader(title: "\(site.name) · 最新更新", badge: site.capability.badgeText)
                        posterGrid(items: siteVideos, openInSearchIfDouban: false)
                    }

                    // 豆瓣推荐海报墙（点击任意海报自动触发多源聚合搜索）
                    sectionHeader(title: selectedDoubanTab.rawValue, badge: "豆瓣精选")
                    if isLoading && doubanItems.isEmpty {
                        ProgressView("正在加载影视推荐...")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if doubanItems.isEmpty {
                        emptyPromptView
                    } else {
                        posterGrid(items: doubanItems, openInSearchIfDouban: true)
                    }
                }
                .padding(.bottom, 24)
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationBarHidden(true)
            .task {
                await reloadData()
            }
            .onChange(of: selectedDoubanTab) { _ in
                Task { await loadDouban() }
            }
            .onChange(of: appState.activeSiteKey) { _ in
                Task { await loadActiveSite() }
            }
            .sheet(isPresented: $showSitePicker) {
                SitePickerSheet()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showConfigImport) {
                ConfigImportSheet()
                    .environmentObject(appState)
            }
            .navigationDestination(isPresented: $showSearch) {
                SearchView(initialKeyword: searchPresetKeyword)
                    .environmentObject(appState)
            }
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                showSitePicker = true
            } label: {
                HStack(spacing: 6) {
                    Image("FoxLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(appState.activeSite?.name ?? "选择首页")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.1), in: Capsule())
            }

            Button {
                searchPresetKeyword = ""
                showSearch = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    Text("全网聚合搜索 / 4K 盘搜")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: Capsule())
            }

            Button {
                showConfigImport = true
            } label: {
                Image(systemName: "qrcode.viewfinder")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var doubanTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(DoubanTab.allCases) { tab in
                    Button {
                        selectedDoubanTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(selectedDoubanTab == tab ? .bold : .regular))
                            .foregroundColor(selectedDoubanTab == tab ? .white : .secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                selectedDoubanTab == tab ? Color.accentColor : Color.white.opacity(0.06),
                                in: Capsule()
                            )
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var bannerItems: [VideoItem] {
        Array(doubanItems.prefix(5))
    }

    private var bannerCarousel: some View {
        TabView {
            ForEach(bannerItems) { item in
                Button {
                    searchPresetKeyword = item.title
                    showSearch = true
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        AsyncImage(url: URL(string: item.posterURL)) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            default:
                                LinearGradient(
                                    colors: [Color.accentColor.opacity(0.35), Color.black],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        }
                        .frame(height: 185)
                        .clipped()

                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.85)],
                            startPoint: .center,
                            endPoint: .bottom
                        )

                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline.bold())
                                    .foregroundColor(.white)
                                Text("点击一键多源聚合搜索播放")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.8))
                            }
                            Spacer()
                            if let rating = item.rating {
                                Text(rating)
                                    .font(.caption.bold())
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.orange, in: Capsule())
                            }
                        }
                        .padding(14)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 16)
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 195)
    }

    private func sectionHeader(title: String, badge: String) -> some View {
        HStack {
            Text(title)
                .font(.headline.bold())
                .foregroundColor(.white)
            Spacer()
            Text(badge)
                .font(.caption2.weight(.semibold))
                .foregroundColor(.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
        }
        .padding(.horizontal, 16)
    }

    private func posterGrid(items: [VideoItem], openInSearchIfDouban: Bool) -> some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(items) { item in
                if openInSearchIfDouban || item.siteKey == "douban" {
                    Button {
                        searchPresetKeyword = item.title
                        showSearch = true
                    } label: {
                        PosterCardView(item: item)
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        VideoDetailView(item: item)
                    } label: {
                        PosterCardView(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var emptyPromptView: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 40))
                .foregroundColor(.accentColor)
            Text("暂无内容，点击右上角导入 TVBox 配置或下拉刷新")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button("立即导入配置") {
                showConfigImport = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func reloadData() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await loadDouban() }
            group.addTask { await loadActiveSite() }
        }
    }

    private func loadDouban() async {
        isLoading = true
        let list = await DoubanService.fetch(tab: selectedDoubanTab)
        self.doubanItems = list
        isLoading = false
    }

    private func loadActiveSite() async {
        guard let site = appState.activeSite, site.capability.isSupportedOniOS else {
            siteCategories = []
            siteVideos = []
            return
        }
        if let (cats, vids) = try? await SiteEngine.fetchHome(site: site) {
            self.siteCategories = cats
            self.siteVideos = vids
        }
    }
}

struct PosterCardView: View {
    let item: VideoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                AsyncImage(url: URL(string: item.posterURL)) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: "film")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if let rating = item.rating, !rating.isEmpty {
                    Text(rating)
                        .font(.caption2.bold())
                        .foregroundColor(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                } else if let res = item.resolutionTag {
                    Text(res)
                        .font(.caption2.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                }
            }

            Text(item.title)
                .font(.caption.weight(.medium))
                .foregroundColor(.white)
                .lineLimit(1)

            if !item.remarks.isEmpty {
                Text(item.remarks)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
