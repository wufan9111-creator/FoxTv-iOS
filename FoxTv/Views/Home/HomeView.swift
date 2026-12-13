import SwiftUI

/// 清爽首页：左上角 Logo 切源 + 搜索框 + 订阅导入；下方直接展示当前站点的真实分类、轮播与片单墙
struct HomeView: View {
    @EnvironmentObject private var appState: AppState

    @State private var categories: [VideoCategory] = []
    @State private var selectedCategoryId: String? = nil // nil 表示当前站点“全部/推荐”
    @State private var videos: [VideoItem] = []
    @State private var currentPage: Int = 1
    @State private var isLoading: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var loadError: String?

    @State private var showSitePicker = false
    @State private var showSearch = false
    @State private var showConfigImport = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    topHeaderBar

                    if !categories.isEmpty {
                        categoryTabStrip
                    }

                    if isLoading && videos.isEmpty {
                        ProgressView("正在加载「\(appState.activeSite?.name ?? "站点")」片单...")
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if let loadError, videos.isEmpty {
                        errorPromptView(message: loadError)
                    } else if videos.isEmpty {
                        emptyPromptView
                    } else {
                        if selectedCategoryId == nil && bannerItems.count >= 2 {
                            bannerCarousel
                        }

                        posterGrid

                        if selectedCategoryId != nil {
                            loadMoreFooter
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .refreshable {
                await loadCurrentSiteHome()
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationBarHidden(true)
            .task(id: "\(appState.configURL)|\(appState.activeSite?.key ?? "")") {
                selectedCategoryId = nil
                currentPage = 1
                await loadCurrentSiteHome()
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
                SearchView()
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
                showSearch = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    Text("全站聚合搜索")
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

    private var categoryTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "推荐", id: nil)
                ForEach(categories.prefix(20)) { cat in
                    categoryChip(title: cat.name, id: cat.id)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func categoryChip(title: String, id: String?) -> some View {
        let isSelected = (selectedCategoryId == id)
        return Button {
            guard selectedCategoryId != id else { return }
            selectedCategoryId = id
            currentPage = 1
            Task {
                if let id {
                    await loadCategory(id: id, page: 1, append: false)
                } else {
                    await loadCurrentSiteHome()
                }
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected ? .bold : .regular))
                .foregroundColor(isSelected ? .white : .secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected ? Color.accentColor : Color.white.opacity(0.06),
                    in: Capsule()
                )
        }
    }

    private var bannerItems: [VideoItem] {
        Array(videos.filter { !$0.posterURL.isEmpty }.prefix(5))
    }

    private var bannerCarousel: some View {
        TabView {
            ForEach(bannerItems) { item in
                NavigationLink {
                    VideoDetailView(item: item)
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        CachedAsyncImage(
                            urlString: item.posterURL,
                            siteUA: appState.activeSite?.ua,
                            siteHeaders: appState.activeSite?.headers
                        ) {
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.35), Color.black],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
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
                                    .lineLimit(1)
                                if !item.remarks.isEmpty {
                                    Text(item.remarks)
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.8))
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if let res = item.resolutionTag {
                                Text(res)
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
                .buttonStyle(.plain)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 195)
    }

    private var posterGrid: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(videos) { item in
                NavigationLink {
                    VideoDetailView(item: item)
                } label: {
                    PosterCardView(
                        item: item,
                        siteUA: appState.activeSite?.ua,
                        siteHeaders: appState.activeSite?.headers
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private var loadMoreFooter: some View {
        HStack {
            Spacer()
            if isLoadingMore {
                ProgressView()
            } else {
                Button("加载更多") {
                    guard let catId = selectedCategoryId else { return }
                    currentPage += 1
                    Task { await loadCategory(id: catId, page: currentPage, append: true) }
                }
                .font(.subheadline)
                .foregroundColor(.accentColor)
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    private func errorPromptView(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 38))
                .foregroundColor(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 12) {
                Button("重试") {
                    Task { await loadCurrentSiteHome() }
                }
                .buttonStyle(.borderedProminent)

                Button("切换站点") {
                    showSitePicker = true
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private var emptyPromptView: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 40))
                .foregroundColor(.accentColor)
            Text("当前站点暂无片单，请点击左上角切换其他站点")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button("选择其他站点") {
                showSitePicker = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private func loadCurrentSiteHome() async {
        guard let site = appState.activeSite else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }

        do {
            let (cats, list) = try await SiteEngine.fetchHome(site: site)
            self.categories = cats
            if list.isEmpty, let firstCat = cats.first {
                // 部分站点（如虎牙/斗鱼 drpy2）首页仅返回分类列表，自动拉取首个分类内容
                self.selectedCategoryId = firstCat.id
                let catList = try await SiteEngine.fetchCategory(site: site, categoryId: firstCat.id, page: 1)
                self.videos = catList
            } else {
                self.videos = list
            }
        } catch {
            self.loadError = "加载「\(site.name)」失败：\(error.localizedDescription)"
            self.videos = []
        }
    }

    private func loadCategory(id: String, page: Int, append: Bool) async {
        guard let site = appState.activeSite else { return }
        if append {
            isLoadingMore = true
        } else {
            isLoading = true
            loadError = nil
        }
        defer {
            isLoading = false
            isLoadingMore = false
        }

        do {
            let list = try await SiteEngine.fetchCategory(site: site, categoryId: id, page: page)
            if append {
                let existingIds = Set(self.videos.map { $0.id })
                let newItems = list.filter { !existingIds.contains($0.id) }
                self.videos.append(contentsOf: newItems)
            } else {
                self.videos = list
            }
        } catch {
            if !append {
                self.loadError = "加载分类失败：\(error.localizedDescription)"
            }
        }
    }
}

struct PosterCardView: View {
    let item: VideoItem
    var siteUA: String? = nil
    var siteHeaders: [String: String]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                CachedAsyncImage(
                    urlString: item.posterURL,
                    siteUA: siteUA,
                    siteHeaders: siteHeaders
                ) {
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "film")
                            .foregroundColor(.secondary)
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
