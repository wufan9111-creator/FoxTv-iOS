import SwiftUI

/// 清爽首页：左上角 Logo 一键切源 + 全站聚合搜索；毛玻璃卡片式轮播 + 站点分类片单墙 + 豆瓣跳聚合搜索 + 猫源配置中心直达
struct HomeView: View {
    @EnvironmentObject private var appState: AppState

    @State private var categories: [VideoCategory] = []
    @State private var selectedCategoryId: String? = nil // nil 表示当前站点“推荐/全部”
    @State private var videos: [VideoItem] = []
    @State private var currentPage: Int = 1
    @State private var isLoading: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var loadError: String?

    @State private var showSitePicker = false
    @State private var showSearch = false
    @State private var searchPresetKeyword = ""
    @State private var configCenterTarget: IdentifiableURL?
    @State private var detectedConfigCenterURL: URL?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var isActiveDouban: Bool {
        // 启动预热阶段若尚未选中站点且已有豆瓣缓存，默认按豆瓣推荐墙模式交互（点击直跳聚搜）
        if let site = appState.activeSite {
            return site.isDoubanSite
        }
        return !videos.isEmpty || !appState.cachedDoubanVideos.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 固定顶栏：移出 ScrollView 之外，避免 iPad 上 ScrollView/.refreshable 吞掉点击事件
                topHeaderBar
                    .padding(.bottom, 10)
                    .background(Color(red: 0.05, green: 0.06, blue: 0.09))

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !categories.isEmpty {
                            categoryTabStrip
                        }

                        // 当前为「配置|中心」站点或检测到猫源配置中心入口时，展示一键打开卡片
                        if appState.activeSite?.isConfigCenterSite == true || detectedConfigCenterURL != nil {
                            configCenterBanner
                        }

                        if appState.isLoadingConfig && videos.isEmpty && appState.cachedDoubanVideos.isEmpty {
                            VStack(spacing: 14) {
                                ProgressView()
                                    .controlSize(.large)
                                Text("正在启动主源一，请稍候…")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 300)
                        } else if appState.usableSites.isEmpty && videos.isEmpty && appState.cachedDoubanVideos.isEmpty {
                            bootstrapFailedView
                        } else if isLoading && videos.isEmpty {
                            VStack(spacing: 14) {
                                ProgressView("正在加载「\(appState.activeSite?.name ?? "站点")」片单...")
                                Button("切换其他站点") {
                                    showSitePicker = true
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                            .frame(maxWidth: .infinity, minHeight: 260)
                        } else if let loadError, videos.isEmpty {
                            errorPromptView(message: loadError)
                        } else if videos.isEmpty {
                            emptyPromptView
                        } else {
                            if (selectedCategoryId == nil || (isActiveDouban && selectedCategoryId == DoubanTab.recommend.rawValue)) && bannerItems.count >= 2 {
                                bannerCarousel
                            }

                            posterGrid

                            if selectedCategoryId != nil {
                                loadMoreFooter
                            }
                        }
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await loadCurrentSiteHome()
                }
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                // 启动瞬间立即展示本地缓存的豆瓣片单与分类，绝不空白转圈
                if videos.isEmpty && !appState.cachedDoubanVideos.isEmpty {
                    categories = DoubanTab.allCases.map { VideoCategory(id: $0.rawValue, name: $0.rawValue) }
                    selectedCategoryId = DoubanTab.recommend.rawValue
                    videos = appState.cachedDoubanVideos
                }
            }
            .task(id: "\(appState.configURL)|\(appState.activeSite?.key ?? "")") {
                let targetIsDouban = appState.activeSite?.isDoubanSite ?? true
                if targetIsDouban && !appState.cachedDoubanVideos.isEmpty {
                    // 豆瓣首页命中本地缓存：保留缓存海报墙并后台静默刷新，零转圈闪烁
                    categories = DoubanTab.allCases.map { VideoCategory(id: $0.rawValue, name: $0.rawValue) }
                    selectedCategoryId = DoubanTab.recommend.rawValue
                    videos = appState.cachedDoubanVideos
                    currentPage = 1
                    loadError = nil
                    detectedConfigCenterURL = nil
                } else {
                    // 切至非豆瓣站点：立即清空上一个站点的分类条与片单，防止顶部标签残留
                    categories = []
                    videos = []
                    selectedCategoryId = nil
                    currentPage = 1
                    loadError = nil
                    detectedConfigCenterURL = nil
                }
                await loadCurrentSiteHome()
            }
            .sheet(isPresented: $showSitePicker) {
                SitePickerSheet()
                    .environmentObject(appState)
            }
            .sheet(item: $configCenterTarget) { target in
                InAppWebViewSheet(url: target.url, title: "猫源配置中心")
            }
            .navigationDestination(isPresented: $showSearch) {
                SearchView(initialKeyword: searchPresetKeyword)
                    .environmentObject(appState)
            }
        }
    }

    // 顶栏仅保留左上角 Logo 切源 + 全站聚合搜索框（已隐藏手动扫码导入按钮）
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                searchPresetKeyword = ""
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var configCenterBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "gearshape.2.fill")
                .font(.title2)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("CatPawOpen 本地配置中心")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                Text("打开本地网页登录配置夸克 / UC / 百度等网盘 Cookie")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("打开配置中心") {
                Task { await openConfigCenter() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16)
    }

    private var categoryTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !isActiveDouban {
                    categoryChip(title: "推荐", id: nil)
                }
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

    /// 毛玻璃卡片式轮播图：底层模糊氛围底图 + 左侧完整竖版海报(96x140) + 右侧标题/评分/备注，任意机型比例协调不变形
    private var bannerCarousel: some View {
        let currentUA = appState.activeSite?.ua
        let currentHeaders = appState.activeSite?.headers
        return TabView {
            ForEach(bannerItems) { item in
                Group {
                    if isActiveDouban {
                        Button {
                            searchPresetKeyword = item.title
                            showSearch = true
                        } label: {
                            bannerCardContent(item: item, siteUA: currentUA, siteHeaders: currentHeaders)
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            VideoDetailView(item: item)
                        } label: {
                            bannerCardContent(item: item, siteUA: currentUA, siteHeaders: currentHeaders)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(maxWidth: .infinity)
        .frame(height: 184)
    }

    private func bannerCardContent(item: VideoItem, siteUA: String?, siteHeaders: [String: String]?) -> some View {
        ZStack {
            // 底层：铺满海报 + 高斯模糊 + 深色半透明氛围蒙层
            CachedAsyncImage(
                urlString: item.posterURL,
                siteUA: siteUA,
                siteHeaders: siteHeaders
            ) {
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.35), Color.black],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .frame(maxWidth: .infinity)
            .frame(height: 172)
            .blur(radius: 22)
            .clipped()
            .overlay(
                LinearGradient(
                    colors: [Color.black.opacity(0.55), Color.black.opacity(0.72)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )

            // 前景：左侧完整圆角竖版海报 + 右侧标题与胶囊标签
            HStack(spacing: 14) {
                CachedAsyncImage(
                    urlString: item.posterURL,
                    siteUA: siteUA,
                    siteHeaders: siteHeaders
                ) {
                    ZStack {
                        Color.white.opacity(0.1)
                        Image(systemName: "film")
                            .foregroundColor(.secondary)
                    }
                }
                .frame(width: 96, height: 140)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.45), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title)
                        .font(.headline.bold())
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if let rating = item.rating, !rating.isEmpty {
                            Text("评分 \(rating)")
                                .font(.caption2.bold())
                                .foregroundColor(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange, in: Capsule())
                        }
                        if let res = item.resolutionTag {
                            Text(res)
                                .font(.caption2.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor, in: Capsule())
                        }
                        if !item.remarks.isEmpty {
                            Text(item.remarks)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.16), in: Capsule())
                        }
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        Image(systemName: isActiveDouban ? "magnifyingglass" : "play.circle.fill")
                            .font(.caption)
                        Text(isActiveDouban ? "点击全站聚合搜索" : "点击查看详情播放")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundColor(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 172)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
        )
    }

    private var posterGrid: some View {
        let currentUA = appState.activeSite?.ua
        let currentHeaders = appState.activeSite?.headers
        let doubanMode = isActiveDouban
        return LazyVGrid(columns: columns, spacing: 14) {
            ForEach(videos) { item in
                if doubanMode {
                    // 豆瓣推荐墙：点击直接跳转 SearchView 触发全站并发聚合搜索
                    Button {
                        searchPresetKeyword = item.title
                        showSearch = true
                    } label: {
                        PosterCardView(
                            item: item,
                            siteUA: currentUA,
                            siteHeaders: currentHeaders
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        VideoDetailView(item: item)
                    } label: {
                        PosterCardView(
                            item: item,
                            siteUA: currentUA,
                            siteHeaders: currentHeaders
                        )
                    }
                    .buttonStyle(.plain)
                }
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

                if message.contains("配置中心") || message.localizedCaseInsensitiveContains("cookie") || appState.activeSite?.capability == .catPawOpen {
                    Button("打开配置中心登录") {
                        Task { await openConfigCenter(hint: message) }
                    }
                    .buttonStyle(.bordered)
                }

                Button("全站搜索") {
                    searchPresetKeyword = ""
                    showSearch = true
                }
                .buttonStyle(.bordered)

                Button("切换站点") {
                    showSitePicker = true
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private var bootstrapFailedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40))
                .foregroundColor(.orange)
            Text("主源一连接失败")
                .font(.headline)
                .foregroundColor(.white)
            if let err = appState.configError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            HStack(spacing: 12) {
                Button("重新连接主源一") {
                    Task { await appState.bootstrapDefaultSourceIfNeeded() }
                }
                .buttonStyle(.borderedProminent)

                Button("切换备用线") {
                    showSitePicker = true
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var emptyPromptView: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 40))
                .foregroundColor(.accentColor)
            Text("当前站点暂无片单，请点击左上角切换其他站点")
                .font(.subheadline)
                .foregroundColor(.secondary)
            HStack(spacing: 12) {
                if appState.activeSite?.isConfigCenterSite == true {
                    Button("打开配置中心") {
                        Task { await openConfigCenter() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("选择其他站点") {
                    showSitePicker = true
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private func openConfigCenter(hint: String? = nil) async {
        let configSite = appState.config.sites.first(where: { $0.isConfigCenterSite }) ?? appState.activeSite
        if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: configSite, hintText: hint) {
            self.detectedConfigCenterURL = url
            self.configCenterTarget = IdentifiableURL(url: url)
        } else {
            self.loadError = "暂未获取到猫源配置中心地址，请确认当前已切换至「主源一」"
        }
    }

    private func loadCurrentSiteHome() async {
        // 若猫源仍在后台预热尚未选中站点，直接先行拉取并渲染内置豆瓣首页片单
        guard let site = appState.activeSite else {
            let doubanCats = DoubanTab.allCases.map { VideoCategory(id: $0.rawValue, name: $0.rawValue) }
            if categories.isEmpty {
                categories = doubanCats
                selectedCategoryId = DoubanTab.recommend.rawValue
            }
            let fresh = await DoubanService.fetch(tab: .recommend, page: 1)
            if !fresh.isEmpty {
                self.videos = fresh
                appState.saveDoubanCache(fresh)
            }
            return
        }

        let keepDoubanCache = site.isDoubanSite && !appState.cachedDoubanVideos.isEmpty
        if !keepDoubanCache {
            categories = []
            videos = []
            selectedCategoryId = nil
        }
        loadError = nil
        detectedConfigCenterURL = nil
        isLoading = !keepDoubanCache
        defer { isLoading = false }

        // 若直接切到「配置|中心」站点，顺带探测配置中心本地地址
        if site.isConfigCenterSite {
            if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: site) {
                detectedConfigCenterURL = url
            }
        }

        do {
            let (cats, list) = try await SiteEngine.fetchHome(site: site)
            self.categories = cats
            if site.isDoubanSite {
                self.selectedCategoryId = cats.first?.id ?? DoubanTab.recommend.rawValue
                if !list.isEmpty {
                    self.videos = list
                    appState.saveDoubanCache(list)
                }
            } else if list.isEmpty, let firstCat = cats.first {
                self.selectedCategoryId = firstCat.id
                let catList = try await SiteEngine.fetchCategory(site: site, categoryId: firstCat.id, page: 1)
                self.videos = catList
            } else {
                self.videos = list
            }
        } catch {
            if !keepDoubanCache {
                self.loadError = "加载「\(site.name)」失败：\(error.localizedDescription)"
                self.videos = []
            }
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
