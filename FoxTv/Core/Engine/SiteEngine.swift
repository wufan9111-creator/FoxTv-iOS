import Foundation

/// 统一站点调度与流式多源并发聚合搜索引擎
enum SiteEngine {

    static func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        switch site.capability {
        case .cms:
            return try await CMSClient.fetchHome(site: site)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchHome(site: site)
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchHome(site: site)
        case .cloudNative:
            return await PanSearchService.shared.fetchHome(site: site)
        case .bilibili, .t4Remote, .jarUnsupported:
            return ([], [])
        }
    }

    static func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async throws -> [VideoItem] {
        switch site.capability {
        case .cms:
            return try await CMSClient.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .cloudNative:
            return await PanSearchService.shared.fetchCategory(site: site, categoryId: categoryId, page: page)
        case .bilibili, .t4Remote, .jarUnsupported:
            return []
        }
    }

    static func fetchDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        switch site.capability {
        case .cms:
            return try await CMSClient.fetchDetail(site: site, vodId: vodId)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchDetail(site: site, vodId: vodId)
        case .catPawOpen:
            return try await CatPawOpenRuntime.shared.fetchDetail(site: site, vodId: vodId)
        case .cloudNative:
            return try await PanSearchService.shared.resolveShareDetail(site: site, vodId: vodId)
        case .bilibili, .t4Remote, .jarUnsupported:
            throw URLError(.unsupportedURL)
        }
    }

    /// 流式多源并发聚合搜索：
    /// 1. 严格过滤不可搜、豆瓣、配置中心、我的网盘与公告占位项；
    /// 2. 每站 8 秒独立超时保护，超时自动取消不拖慢全局；
    /// 3. 哪个站点先返回结果立刻 yield，UI 实时渲染，告别死等转圈。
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
                        if !batch.isEmpty {
                            continuation.yield(batch)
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
                case .cms:
                    return (try? await CMSClient.search(site: site, keyword: keyword)) ?? []
                case .drpyJS:
                    return (try? await DrpyJSEngine.shared.search(site: site, keyword: keyword)) ?? []
                case .catPawOpen:
                    return (try? await CatPawOpenRuntime.shared.search(site: site, keyword: keyword)) ?? []
                case .cloudNative:
                    return await PanSearchService.shared.searchAsVideos(keyword: keyword, site: site)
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

    static func sortResults(_ items: [VideoItem], sortByQualityFirst: Bool) -> [VideoItem] {
        items.sorted { a, b in
            if sortByQualityFirst {
                let qa = qualityRank(a.resolutionTag)
                let qb = qualityRank(b.resolutionTag)
                if qa != qb { return qa > qb }
            }
            let la = a.latencyMs ?? 9999
            let lb = b.latencyMs ?? 9999
            return la < lb
        }
    }

    private static func qualityRank(_ tag: String?) -> Int {
        switch tag {
        case "4K": return 4
        case "1080P": return 3
        case "720P": return 2
        default: return 1
        }
    }
}
