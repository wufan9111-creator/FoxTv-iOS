import Foundation

/// 统一站点调度与流式多源并发聚合搜索引擎（猫抓 CatPawOpen 单主线 + drpy2 / CMS 兼容）
enum SiteEngine {

    static func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        // 「豆瓣|首页」改走内置原生 DoubanService，2 秒秒开，摆脱猫源豆瓣爬虫卡死
        if site.isDoubanSite {
            let cats = DoubanTab.allCases.map { VideoCategory(id: $0.rawValue, name: $0.rawValue) }
            let items = await DoubanService.fetch(tab: .recommend, page: 1)
            return (cats, items)
        }
        switch site.capability {
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchHome(site: site)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchHome(site: site)
        case .cms:
            return try await CMSClient.fetchHome(site: site)
        case .cloudNative, .bilibili, .t4Remote, .jarUnsupported:
            return ([], [])
        }
    }

    static func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async throws -> [VideoItem] {
        if site.isDoubanSite {
            let tab = DoubanTab(rawValue: categoryId) ?? .recommend
            return await DoubanService.fetch(tab: tab, page: page)
        }
        switch site.capability {
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .cms:
            return try await CMSClient.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .cloudNative, .bilibili, .t4Remote, .jarUnsupported:
            return []
        }
    }

    static func fetchDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        switch site.capability {
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchDetail(site: site, vodId: vodId)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchDetail(site: site, vodId: vodId)
        case .cms:
            return try await CMSClient.fetchDetail(site: site, vodId: vodId)
        case .cloudNative, .bilibili, .t4Remote, .jarUnsupported:
            throw URLError(.unsupportedURL)
        }
    }

    /// 流式多源并发聚合搜索：
    /// 1. 严格过滤不可搜、豆瓣、配置中心、我的网盘与公告占位项；
    /// 2. 每站 8 秒独立超时保护，超时自动取消不拖慢全局；
    /// 3. 哪个站点先返回结果立刻 yield，UI 实时渲染。
    static func aggregateSearchStream(
        keyword: String,
        sites: [TVBoxSite],
        perSiteTimeoutSeconds: Double = 8.0
    ) -> AsyncStream<[VideoItem]> {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetSites = sites.filter { $0.isSearchEligible }

        return AsyncStream { continuation in
            guard !trimmed.isEmpty, !targetSites.isEmpty else {
                continuation.finish()
                return
            }

            let task = Task {
                await withTaskGroup(of: [VideoItem].self) { group in
                    for site in targetSites {
                        group.addTask {
                            await searchSingleSiteWithTimeout(
                                site: site,
                                keyword: trimmed,
                                timeoutSeconds: perSiteTimeoutSeconds
                            )
                        }
                    }

                    for await batch in group {
                        if Task.isCancelled { break }
                        // 1. 过滤掉明确低于 1080P 的低画质结果（未标清晰度的秒播源保留）
                        // 2. 关键词相关性过滤：剔除站点搜不到时强行返回的热门凑数片
                        let filtered = batch.filter { !$0.isLowQuality && isTitleRelevant(title: $0.title, keyword: trimmed) }
                        if !filtered.isEmpty {
                            continuation.yield(filtered)
                        }
                    }
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func searchSingleSiteWithTimeout(
        site: TVBoxSite,
        keyword: String,
        timeoutSeconds: Double
    ) async -> [VideoItem] {
        await withTaskGroup(of: [VideoItem].self) { group in
            group.addTask {
                switch site.capability {
                case .catPawOpen:
                    return (try? await CatPawOpenRuntime.shared.search(site: site, keyword: keyword)) ?? []
                case .drpyJS:
                    return (try? await DrpyJSEngine.shared.search(site: site, keyword: keyword)) ?? []
                case .cms:
                    return (try? await CMSClient.search(site: site, keyword: keyword)) ?? []
                default:
                    return []
                }
            }

            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                return []
            }

            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }

    /// 归一化片名/关键词（去空格与常见标点、转小写）
    static func normalizedSearchText(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) &&
            !CharacterSet.punctuationCharacters.contains(scalar) &&
            !CharacterSet.symbols.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars)).lowercased()
    }

    /// 关键词相关性校验：剔除站点搜不到时强行返回的毫不相干热门凑数片
    static func isTitleRelevant(title: String, keyword: String) -> Bool {
        let normTitle = normalizedSearchText(title)
        let normKeyword = normalizedSearchText(keyword)
        guard !normTitle.isEmpty, !normKeyword.isEmpty else { return false }

        // 1. 整体直接包含
        if normTitle.contains(normKeyword) {
            return true
        }

        // 2. 多词空格分词：所有非空词段均命中
        let tokens = keyword
            .components(separatedBy: .whitespacesAndNewlines)
            .map(normalizedSearchText)
            .filter { !$0.isEmpty }
        if tokens.count > 1 && tokens.allSatisfy({ normTitle.contains($0) }) {
            return true
        }

        // 3. 长片名（>= 4 字）允许有序字符高比例命中（>= 75%），兼顾如带副标题/简称的匹配
        if normKeyword.count >= 4 {
            let titleSet = Set(normTitle)
            let matched = normKeyword.filter { titleSet.contains($0) }.count
            if Double(matched) / Double(normKeyword.count) >= 0.75 {
                return true
            }
        }
        return false
    }

    /// 片名匹配度打分：3 完全匹配 > 2 前缀匹配 > 1 包含匹配 > 0 高覆盖匹配
    static func titleMatchRank(title: String, keyword: String) -> Int {
        let normTitle = normalizedSearchText(title)
        let normKeyword = normalizedSearchText(keyword)
        guard !normKeyword.isEmpty else { return 0 }
        if normTitle == normKeyword { return 3 }
        if normTitle.hasPrefix(normKeyword) { return 2 }
        if normTitle.contains(normKeyword) { return 1 }
        return 0
    }

    /// 分类内部精准排序：
    /// - 影视分类：片名匹配度 > 来源档位（秒播影视 0 > 正规 4K 网盘 1 > 盘搜兜底 2） > 画质（原画/4K > 1080P） > 响应速度
    /// - 动漫剧 / 直播 / 音乐分类：片名匹配度 > 响应速度
    static func sortResults(
        _ items: [VideoItem],
        keyword: String,
        category: SearchCategory,
        sites: [TVBoxSite]
    ) -> [VideoItem] {
        let hiddenSearchKeys = Set(sites.filter(\.isHiddenPanSearchSite).map(\.key))
        let cloudKeys = Set(sites.filter(\.isCloudPanSite).map(\.key))

        func sourceTier(for item: VideoItem) -> Int {
            if hiddenSearchKeys.contains(item.siteKey) { return 2 } // 盘搜兜底排最末
            if cloudKeys.contains(item.siteKey) { return 1 }        // 正规 4K 网盘居中
            return 0                                                // 秒播影视站最前
        }

        return items.sorted { a, b in
            // 1. 片名匹配度优先
            let ma = titleMatchRank(title: a.title, keyword: keyword)
            let mb = titleMatchRank(title: b.title, keyword: keyword)
            if ma != mb { return ma > mb }

            if category == .movies {
                // 2. 来源档位：秒播 > 正规 4K 网盘 > 盘搜兜底
                let ta = sourceTier(for: a)
                let tb = sourceTier(for: b)
                if ta != tb { return ta < tb }

                // 3. 画质：原画/4K > 1080P > 其他
                let qa = qualityRank(a)
                let qb = qualityRank(b)
                if qa != qb { return qa > qb }
            }

            // 4. 响应速度
            return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
        }
    }

    private static func qualityRank(_ item: VideoItem) -> Int {
        let text = "\(item.resolutionTag ?? "") \(item.remarks)".uppercased()
        if text.contains("原画") || text.contains("REMUX") { return 5 }
        if text.contains("4K") || text.contains("2160") || text.contains("HDR") || text.contains("杜比") { return 4 }
        if text.contains("1080") || text.contains("蓝光") || text.contains("HD") { return 3 }
        if text.contains("720") { return 2 }
        return 1
    }
}
