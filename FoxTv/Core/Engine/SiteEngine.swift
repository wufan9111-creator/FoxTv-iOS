import Foundation

/// 统一站点调度与流式多源并发聚合搜索引擎（猫抓 CatPawOpen 单主线 + drpy2 / CMS 兼容）
enum SiteEngine {

    static func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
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
                        // 过滤掉明确低于 1080P 的低画质结果（未标清晰度的秒播源保留）
                        let filtered = batch.filter { !$0.isLowQuality }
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

    /// 聚合搜索结果三档重排：
    /// 1. 强制优先级：秒播影视站 (0) > 正规 4K 网盘站 (1) > 盘搜兜底站 (2)；
    /// 2. 秒播内部按清晰度（可选）与响应速度排序；
    /// 3. 网盘与盘搜内部按「原画/4K > 1080P > 响应速度」排序。
    static func sortResults(_ items: [VideoItem], sites: [TVBoxSite], sortByQualityFirst: Bool) -> [VideoItem] {
        let hiddenSearchKeys = Set(sites.filter(\.isHiddenPanSearchSite).map(\.key))
        let cloudKeys = Set(sites.filter(\.isCloudPanSite).map(\.key))

        func tier(for item: VideoItem) -> Int {
            if hiddenSearchKeys.contains(item.siteKey) { return 2 } // 盘搜兜底排最末
            if cloudKeys.contains(item.siteKey) { return 1 }        // 正规 4K 网盘居中
            return 0                                                // 秒播影视站最前
        }

        return items.sorted { a, b in
            let ta = tier(for: a)
            let tb = tier(for: b)
            if ta != tb {
                return ta < tb
            }
            if ta > 0 {
                // 网盘 / 盘搜内部：原画/4K > 1080P > 响应速度
                let qa = qualityRank(a)
                let qb = qualityRank(b)
                if qa != qb { return qa > qb }
                return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
            } else {
                // 秒播内部：清晰度（若开启）+ 响应速度
                if sortByQualityFirst {
                    let qa = qualityRank(a)
                    let qb = qualityRank(b)
                    if qa != qb { return qa > qb }
                }
                return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
            }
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
