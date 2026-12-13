import Foundation

/// 盘搜聚合服务：解析配置中网盘搜索站点的 HTML/JSON 结果，提取夸克/UC/阿里云盘 4K 分享链接
final class PanSearchService: @unchecked Sendable {
    static let shared = PanSearchService()
    private init() {}

    func searchAsVideos(keyword: String, site: TVBoxSite) async -> [VideoItem] {
        let start = Date()
        let baseURL = site.extDict?["siteUrl"] ?? "https://so.252035.xyz/"
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword

        let candidates = [
            "\(baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/search?kw=\(encoded)",
            "\(baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/?s=\(encoded)"
        ]

        var foundLinks: [(title: String, url: String, drive: CloudDriveType)] = []

        for candidate in candidates {
            guard let text = try? await DualTrackNetwork.shared.fetchText(
                urlString: candidate,
                track: .mediaOrSite,
                siteUA: site.ua,
                timeout: 10
            ) else { continue }

            let extracted = extractShareLinks(from: text, fallbackTitle: keyword)
            if !extracted.isEmpty {
                foundLinks.append(contentsOf: extracted)
                break
            }
        }

        let latency = Int(Date().timeIntervalSince(start) * 1000)
        return foundLinks.prefix(20).map { item in
            VideoItem(
                id: item.url,
                siteKey: site.key,
                siteName: site.name,
                title: item.title,
                posterURL: "",
                remarks: "\(item.drive.displayName) · 4K原画",
                latencyMs: latency,
                resolutionTag: "4K"
            )
        }
    }

    func resolveShareDetail(site: TVBoxSite, shareURL: String) async throws -> VideoDetail {
        let driveName: String
        if shareURL.contains("quark") { driveName = "夸克4K原画" }
        else if shareURL.contains("uc.cn") { driveName = "UC4K原画" }
        else { driveName = "阿里云盘4K" }

        let ep = VideoEpisode(name: "原画直链播放", url: shareURL)
        return VideoDetail(
            id: shareURL,
            siteKey: site.key,
            siteName: site.name,
            title: "网盘 4K 资源",
            posterURL: "",
            remarks: driveName,
            year: "",
            area: "",
            actor: "",
            director: "",
            synopsis: "点击播放后将使用本机已登录网盘账号转存并通过本地代理播放 4K 原画。若尚未登录，请先前往「我的 → 网盘 4K 管理」扫码登录。",
            routes: [VideoPlayRoute(name: driveName, episodes: [ep])]
        )
    }

    private func extractShareLinks(from text: String, fallbackTitle: String) -> [(title: String, url: String, drive: CloudDriveType)] {
        let patterns: [(CloudDriveType, String)] = [
            (.quark, #"https?://pan\.quark\.cn/s/[A-Za-z0-9]+"#),
            (.uc, #"https?://drive\.uc\.cn/s/[A-Za-z0-9]+"#),
            (.aliyun, #"https?://www\.(?:alipan|aliyundrive)\.com/s/[A-Za-z0-9]+"#)
        ]

        var results: [(String, String, CloudDriveType)] = []
        var seen = Set<String>()

        for (drive, pattern) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let r = Range(match.range, in: text) else { continue }
                let url = String(text[r])
                if seen.insert(url).inserted {
                    results.append(("\(fallbackTitle) [\(drive.displayName)]", url, drive))
                }
            }
        }
        return results
    }
}
