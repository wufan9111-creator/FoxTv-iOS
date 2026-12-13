import Foundation

/// 统一站点调度与多源并发聚合搜索引擎
enum SiteEngine {

    static func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        switch site.capability {
        case .cms:
            return try await CMSClient.fetchHome(site: site)
        case .drpyJS:
            return try await DrpyJSEngine.shared.fetchHome(site: site)
        case .cloudNative:
            let items = await PanSearchService.shared.searchAsVideos(keyword: "4K", site: site)
            return ([VideoCategory(id: "4K", name: "4K 原画"), VideoCategory(id: "电影", name: "热门电影"), VideoCategory(id: "剧集", name: "热门剧集")], items)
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
        case .cloudNative:
            return await PanSearchService.shared.searchAsVideos(keyword: categoryId, site: site)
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
        case .cloudNative:
            return try await PanSearchService.shared.resolveShareDetail(site: site, shareURL: vodId)
        case .bilibili, .t4Remote, .jarUnsupported:
            throw URLError(.unsupportedURL)
        }
    }

    /// 多源并发聚合搜索：并发请求所有可用站点，自动去重并按清晰度与响应速度排序
    static func aggregateSearch(
        keyword: String,
        sites: [TVBoxSite],
        sortByQualityFirst: Bool = true
    ) async -> [VideoItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let targetSites = sites.filter { $0.searchable && $0.capability.isSupportedOniOS }

        var allResults: [VideoItem] = []

        await withTaskGroup(of: [VideoItem].self) { group in
            for site in targetSites {
                group.addTask {
                    switch site.capability {
                    case .cms:
                        return (try? await CMSClient.search(site: site, keyword: trimmed)) ?? []
                    case .drpyJS:
                        return (try? await DrpyJSEngine.shared.search(site: site, keyword: trimmed)) ?? []
                    case .cloudNative:
                        return await PanSearchService.shared.searchAsVideos(keyword: trimmed, site: site)
                    default:
                        return []
                    }
                }
            }

            // 如果当前配置里全都是 Jar 源，保底仍然调用原生网盘盘搜
            if targetSites.isEmpty {
                group.addTask {
                    let fallbackSite = TVBoxSite(
                        key: "foxtv_pan_search",
                        name: "Fox网盘4K",
                        type: 3,
                        api: "pan_native",
                        ext: nil,
                        extDict: nil,
                        searchable: true,
                        quickSearch: true,
                        changeable: false,
                        playerType: 2,
                        timeout: 15,
                        ua: nil,
                        headers: nil
                    )
                    return await PanSearchService.shared.searchAsVideos(keyword: trimmed, site: fallbackSite)
                }
            }

            for await batch in group {
                allResults.append(contentsOf: batch)
            }
        }

        // 合并去重（按 siteKey + title 去重）
        var seen = Set<String>()
        let unique = allResults.filter { item in
            let dedupeKey = "\(item.siteKey)::\(item.title.lowercased())"
            return seen.insert(dedupeKey).inserted
        }

        return unique.sorted { a, b in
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
