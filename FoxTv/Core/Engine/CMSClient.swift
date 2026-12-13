import Foundation

/// 苹果 CMS (MacCMS v10) JSON 采集客户端（支持 type 0/1 站点）
enum CMSClient {

    static func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        guard let url = buildURL(base: site.api, query: ["ac": "list"]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await DualTrackNetwork.shared.fetchData(
            url: url,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers
        )
        let root = try parseJSON(data)
        let categories = parseCategories(root)

        // 同时拉取首页推荐视频（ac=detail）
        let detailURL = buildURL(base: site.api, query: ["ac": "detail", "pg": "1"]) ?? url
        let (detailData, _) = try await DualTrackNetwork.shared.fetchData(
            url: detailURL,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers
        )
        let detailRoot = (try? parseJSON(detailData)) ?? root
        let videos = parseVideos(detailRoot, site: site)
        return (categories, videos)
    }

    static func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async throws -> [VideoItem] {
        guard let url = buildURL(base: site.api, query: ["ac": "detail", "t": categoryId, "pg": "\(page)"]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await DualTrackNetwork.shared.fetchData(
            url: url,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers
        )
        let root = try parseJSON(data)
        return parseVideos(root, site: site)
    }

    static func search(site: TVBoxSite, keyword: String) async throws -> [VideoItem] {
        let start = Date()
        guard let url = buildURL(base: site.api, query: ["ac": "detail", "wd": keyword]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await DualTrackNetwork.shared.fetchData(
            url: url,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers,
            timeout: TimeInterval(site.timeout ?? 12)
        )
        let latency = Int(Date().timeIntervalSince(start) * 1000)
        let root = try parseJSON(data)
        return parseVideos(root, site: site, latencyMs: latency)
    }

    static func fetchDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        guard let url = buildURL(base: site.api, query: ["ac": "detail", "ids": vodId]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await DualTrackNetwork.shared.fetchData(
            url: url,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers
        )
        let root = try parseJSON(data)
        guard let list = root["list"] as? [[String: Any]], let first = list.first else {
            throw URLError(.cannotParseResponse)
        }

        let title = str(first["vod_name"])
        let poster = str(first["vod_pic"])
        let remarks = str(first["vod_remarks"])
        let year = str(first["vod_year"])
        let area = str(first["vod_area"])
        let actor = str(first["vod_actor"])
        let director = str(first["vod_director"])
        let synopsis = stripHTML(str(first["vod_content"]))

        let playFrom = str(first["vod_play_from"]).components(separatedBy: "$$$")
        let playURLs = str(first["vod_play_url"]).components(separatedBy: "$$$")

        var routes: [VideoPlayRoute] = []
        for idx in 0..<max(playFrom.count, playURLs.count) {
            let routeName = idx < playFrom.count && !playFrom[idx].isEmpty ? playFrom[idx] : "线路\(idx + 1)"
            let rawEpisodes = idx < playURLs.count ? playURLs[idx] : ""
            let episodes = parseEpisodes(rawEpisodes)
            if !episodes.isEmpty {
                routes.append(VideoPlayRoute(name: routeName, episodes: episodes))
            }
        }

        return VideoDetail(
            id: vodId,
            siteKey: site.key,
            siteName: site.name,
            title: title,
            posterURL: poster,
            remarks: remarks,
            year: year,
            area: area,
            actor: actor,
            director: director,
            synopsis: synopsis,
            routes: routes
        )
    }

    static func parseEpisodes(_ raw: String) -> [VideoEpisode] {
        raw.components(separatedBy: "#").compactMap { part in
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let pair = trimmed.split(separator: "$", maxSplits: 1)
            if pair.count == 2 {
                return VideoEpisode(name: String(pair[0]), url: String(pair[1]))
            } else if trimmed.hasPrefix("http") {
                return VideoEpisode(name: "正片", url: trimmed)
            }
            return nil
        }
    }

    private static func buildURL(base: String, query: [String: String]) -> URL? {
        guard let baseURL = DualTrackNetwork.shared.normalizedURL(from: base),
              var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = comps.queryItems ?? []
        for (k, v) in query {
            items.removeAll { $0.name == k }
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        return comps.url
    }

    private static func parseJSON(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return obj
    }

    private static func parseCategories(_ root: [String: Any]) -> [VideoCategory] {
        guard let classes = root["class"] as? [[String: Any]] else { return [] }
        return classes.compactMap { item in
            let id = str(item["type_id"])
            let name = str(item["type_name"])
            guard !id.isEmpty, !name.isEmpty else { return nil }
            return VideoCategory(id: id, name: name)
        }
    }

    private static func parseVideos(_ root: [String: Any], site: TVBoxSite, latencyMs: Int? = nil) -> [VideoItem] {
        guard let list = root["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = str(item["vod_id"])
            let title = str(item["vod_name"])
            guard !id.isEmpty, !title.isEmpty else { return nil }
            let remarks = str(item["vod_remarks"])
            return VideoItem(
                id: id,
                siteKey: site.key,
                siteName: site.name,
                title: title,
                posterURL: str(item["vod_pic"]),
                remarks: remarks,
                rating: str(item["vod_douban_score"]).isEmpty ? nil : str(item["vod_douban_score"]),
                year: str(item["vod_year"]).isEmpty ? nil : str(item["vod_year"]),
                area: str(item["vod_area"]).isEmpty ? nil : str(item["vod_area"]),
                category: str(item["type_name"]).isEmpty ? nil : str(item["type_name"]),
                summary: stripHTML(str(item["vod_content"])),
                latencyMs: latencyMs,
                resolutionTag: detectResolution(from: remarks)
            )
        }
    }

    static func detectResolution(from text: String) -> String? {
        let upper = text.uppercased()
        if upper.contains("4K") || upper.contains("2160") || upper.contains("REMUX") { return "4K" }
        if upper.contains("1080") || upper.contains("蓝光") || upper.contains("HD") { return "1080P" }
        if upper.contains("720") { return "720P" }
        return nil
    }

    private static func str(_ val: Any?) -> String {
        if let s = val as? String { return s }
        if let n = val as? NSNumber { return n.stringValue }
        return ""
    }

    private static func stripHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
