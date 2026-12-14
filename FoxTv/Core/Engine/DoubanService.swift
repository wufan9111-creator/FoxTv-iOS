import Foundation

/// 首页豆瓣榜单与推荐数据服务（对标 iBox 首页分类 Tab：推荐/热门电影/热播剧集/热播综艺/榜单）
enum DoubanTab: String, CaseIterable, Identifiable {
    case recommend = "推荐"
    case hotMovies = "热门电影"
    case hotTV = "热播剧集"
    case hotVariety = "热播综艺"
    case movieTop = "电影榜单"
    case tvTop = "电视榜单"

    var id: String { rawValue }

    var apiParams: (type: String, tag: String, sort: String) {
        switch self {
        case .recommend: return ("movie", "热门", "recommend")
        case .hotMovies: return ("movie", "最新", "time")
        case .hotTV: return ("tv", "热门", "recommend")
        case .hotVariety: return ("tv", "综艺", "recommend")
        case .movieTop: return ("movie", "豆瓣高分", "rank")
        case .tvTop: return ("tv", "国产剧", "rank")
        }
    }
}

enum DoubanService {
    static func fetch(tab: DoubanTab, page: Int = 1, limit: Int = 24) async -> [VideoItem] {
        let p = tab.apiParams
        let start = max(0, (page - 1) * limit)
        var comps = URLComponents(string: "https://movie.douban.com/j/search_subjects")!
        comps.queryItems = [
            URLQueryItem(name: "type", value: p.type),
            URLQueryItem(name: "tag", value: p.tag),
            URLQueryItem(name: "sort", value: p.sort),
            URLQueryItem(name: "page_limit", value: "\(limit)"),
            URLQueryItem(name: "page_start", value: "\(start)")
        ]
        guard let url = comps.url else { return [] }
        do {
            let (data, _) = try await DualTrackNetwork.shared.fetchData(
                url: url,
                track: .mediaOrSite,
                extraHeaders: ["Referer": "https://movie.douban.com/"],
                timeout: 12
            )
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let subjects = json["subjects"] as? [[String: Any]] else {
                return []
            }
            return subjects.compactMap { item in
                guard let id = item["id"] as? String,
                      let title = item["title"] as? String else { return nil }
                let rate = (item["rate"] as? String) ?? ""
                let cover = (item["cover"] as? String) ?? ""
                return VideoItem(
                    id: id,
                    siteKey: "douban",
                    siteName: "豆瓣",
                    title: title,
                    posterURL: cover,
                    remarks: rate.isEmpty ? tab.rawValue : "豆瓣 \(rate)",
                    rating: rate.isEmpty ? nil : rate
                )
            }
        } catch {
            return []
        }
    }
}
