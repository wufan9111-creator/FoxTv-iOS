import Foundation

/// 真实网盘影视站解析服务（支持多多云盘 tv.yydsys.top 等标准网盘站首页分类、搜索与详情网盘分享链接提取）
final class PanSearchService: @unchecked Sendable {
    static let shared = PanSearchService()
    private init() {}

    /// 获取网盘影视站首页分类与片单
    func fetchHome(site: TVBoxSite) async -> ([VideoCategory], [VideoItem]) {
        let baseURL = normalizedBaseURL(for: site)
        let categories = [
            VideoCategory(id: "1", name: "电影"),
            VideoCategory(id: "2", name: "剧集"),
            VideoCategory(id: "3", name: "动漫"),
            VideoCategory(id: "4", name: "综艺")
        ]
        guard let html = try? await DualTrackNetwork.shared.fetchText(
            urlString: baseURL,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers,
            timeout: 12
        ) else {
            return (categories, [])
        }
        let items = parseVodCards(from: html, baseURL: baseURL, site: site, latencyMs: nil)
        return (categories, items)
    }

    /// 按分类分页抓取网盘影视站片单
    func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async -> [VideoItem] {
        let baseURL = normalizedBaseURL(for: site)
        let urlStr = "\(baseURL)/index.php/vod/show/id/\(categoryId)/page/\(page).html"
        guard let html = try? await DualTrackNetwork.shared.fetchText(
            urlString: urlStr,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers,
            timeout: 12
        ) else {
            return []
        }
        return parseVodCards(from: html, baseURL: baseURL, site: site, latencyMs: nil)
    }

    /// 搜索网盘影视站并提取真实片单卡片
    func searchAsVideos(keyword: String, site: TVBoxSite) async -> [VideoItem] {
        let start = Date()
        let baseURL = normalizedBaseURL(for: site)
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword

        let searchURL = "\(baseURL)/index.php/vod/search.html?wd=\(encoded)"
        guard let html = try? await DualTrackNetwork.shared.fetchText(
            urlString: searchURL,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers,
            timeout: 12
        ) else {
            return []
        }

        let latency = Int(Date().timeIntervalSince(start) * 1000)
        return parseVodCards(from: html, baseURL: baseURL, site: site, latencyMs: latency)
    }

    /// 解析网盘影视站详情页，提取真实夸克 / UC / 阿里云盘分享链接作为播放线路
    func resolveShareDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        let baseURL = normalizedBaseURL(for: site)

        // 如果 vodId 本身已经是网盘分享链接
        if CloudDriveService.shared.isCloudShareURL(vodId) {
            return buildDirectShareDetail(site: site, title: "网盘 4K 资源", shareLinks: [vodId])
        }

        let detailURL = vodId.hasPrefix("http") ? vodId : "\(baseURL)\(vodId.hasPrefix("/") ? "" : "/")\(vodId)"
        let html = try await DualTrackNetwork.shared.fetchText(
            urlString: detailURL,
            track: .mediaOrSite,
            siteUA: site.ua,
            siteHeaders: site.headers,
            timeout: 12
        )

        let title = extractFirstMatch(in: html, pattern: #"<h1[^>]*>([^<]+)</h1>"#)
            ?? extractFirstMatch(in: html, pattern: #"<title>([^<–-]+)"#)
            ?? "网盘 4K 影视"

        let poster = extractFirstMatch(in: html, pattern: #"data-original="(https?://[^"]+)""#)
            ?? extractFirstMatch(in: html, pattern: #"class="[^"]*lazyload[^"]*"[^>]*src="(https?://[^"]+)""#)
            ?? ""

        let shareLinks = extractShareLinks(from: html)

        if shareLinks.isEmpty {
            return VideoDetail(
                id: vodId,
                siteKey: site.key,
                siteName: site.name,
                title: cleanHTMLText(title),
                posterURL: poster,
                remarks: "网盘资源",
                year: "",
                area: "",
                actor: "",
                director: "",
                synopsis: "该页面未检测到公开的夸克/UC/阿里云盘直出分享链接。",
                routes: []
            )
        }

        return buildDirectShareDetail(site: site, title: cleanHTMLText(title), poster: poster, shareLinks: shareLinks)
    }

    // MARK: - HTML 解析辅助

    private func normalizedBaseURL(for site: TVBoxSite) -> String {
        let raw = site.extDict?["siteUrl"] ?? site.ext ?? "https://tv.yydsys.top"
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func parseVodCards(from html: String, baseURL: String, site: TVBoxSite, latencyMs: Int?) -> [VideoItem] {
        // 匹配带 href="/index.php/vod/detail/id/xxx.html" 与 title="..." 的卡片节点
        let pattern = #"href="(/index\.php/vod/detail/id/\d+\.html)"[^>]*title="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        var items: [VideoItem] = []
        var seen = Set<String>()

        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let path = nsHTML.substring(with: match.range(at: 1))
            let title = cleanHTMLText(nsHTML.substring(with: match.range(at: 2)))
            guard !title.isEmpty, seen.insert(path).inserted else { continue }

            // 在卡片邻近窗口内查找海报图 data-original / src
            let windowStart = max(0, match.range.location - 300)
            let windowLen = min(nsHTML.length - windowStart, 900)
            let snippet = nsHTML.substring(with: NSRange(location: windowStart, length: windowLen))
            let rawPoster = extractFirstMatch(in: snippet, pattern: #"data-original="([^"]+)""#)
                ?? extractFirstMatch(in: snippet, pattern: #"data-src="([^"]+)""#)
                ?? ""
            let posterURL: String
            if rawPoster.hasPrefix("http") {
                posterURL = rawPoster
            } else if rawPoster.hasPrefix("/") {
                posterURL = baseURL + rawPoster
            } else {
                posterURL = ""
            }

            items.append(VideoItem(
                id: path,
                siteKey: site.key,
                siteName: site.name,
                title: title,
                posterURL: posterURL,
                remarks: "网盘 4K",
                latencyMs: latencyMs,
                resolutionTag: "4K"
            ))

            if items.count >= 48 { break }
        }
        return items
    }

    private func extractShareLinks(from text: String) -> [String] {
        let pattern = #"https?://(?:pan\.quark\.cn|drive\.uc\.cn|www\.(?:alipan|aliyundrive)\.com)/s/[A-Za-z0-9]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var result: [String] = []
        var seen = Set<String>()
        for m in regex.matches(in: text, range: range) {
            if let r = Range(m.range, in: text) {
                let link = String(text[r])
                if seen.insert(link).inserted {
                    result.append(link)
                }
            }
        }
        return result
    }

    private func buildDirectShareDetail(site: TVBoxSite, title: String, poster: String = "", shareLinks: [String]) -> VideoDetail {
        var grouped: [String: [VideoEpisode]] = [:]
        for (idx, link) in shareLinks.enumerated() {
            let groupName: String
            if link.contains("quark") { groupName = "夸克 4K" }
            else if link.contains("uc.cn") { groupName = "UC 4K" }
            else { groupName = "阿里云盘 4K" }

            grouped[groupName, default: []].append(VideoEpisode(name: "原画线路 \(idx + 1)", url: link))
        }

        let routes = grouped.sorted { $0.key < $1.key }.map { VideoPlayRoute(name: $0.key, episodes: $0.value) }
        return VideoDetail(
            id: shareLinks.first ?? title,
            siteKey: site.key,
            siteName: site.name,
            title: title,
            posterURL: poster,
            remarks: "网盘 4K 原画",
            year: "",
            area: "",
            actor: "",
            director: "",
            synopsis: "点击下方网盘原画线路，App 将使用本机 Keychain 中已登录的网盘账号通过本地代理播放 4K 原画。若尚未登录，请先在「我的 → 网盘 4K 管理」扫码授权。",
            routes: routes
        )
    }

    private func extractFirstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private func cleanHTMLText(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
