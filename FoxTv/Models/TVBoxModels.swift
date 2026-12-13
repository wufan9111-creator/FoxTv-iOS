import Foundation

// MARK: - TVBox 顶层配置模型

struct TVBoxConfig: Codable, Equatable {
    var spider: String?
    var wallpaper: String?
    var logo: String?
    var sites: [TVBoxSite]
    var lives: [TVBoxLiveSource]
    var hosts: [String: String]
    var parses: [TVBoxParse]

    init(
        spider: String? = nil,
        wallpaper: String? = nil,
        logo: String? = nil,
        sites: [TVBoxSite] = [],
        lives: [TVBoxLiveSource] = [],
        hosts: [String: String] = [:],
        parses: [TVBoxParse] = []
    ) {
        self.spider = spider
        self.wallpaper = wallpaper
        self.logo = logo
        self.sites = sites
        self.lives = lives
        self.hosts = hosts
        self.parses = parses
    }
}

/// 站点能力分类（方便在 iOS 端精准调度）
enum SiteCapability: String, Codable, Hashable {
    case cms          // type 0/1 苹果 CMS 采集源
    case drpyJS       // type 3 drpy2 JS 源
    case catPawOpen   // CatPawOpen (猫源) Node 运行时站点
    case cloudNative  // 原生网盘/盘搜模块覆盖（玩偶/聚剧/盘搜/易搜/盘她/盘他/抠抠/优汐/我的云盘）
    case bilibili     // B站合集 JSON 类
    case t4Remote     // T4 远程接口
    case jarUnsupported // 加密 Jar 源（iOS 不可直接运行）

    var badgeText: String {
        switch self {
        case .cms: return "CMS"
        case .drpyJS: return "JS"
        case .catPawOpen: return "猫源"
        case .cloudNative: return "网盘"
        case .bilibili: return "合集"
        case .t4Remote: return "T4"
        case .jarUnsupported: return "Jar"
        }
    }

    var isSupportedOniOS: Bool {
        self != .jarUnsupported
    }
}

struct TVBoxSite: Identifiable, Codable, Equatable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let type: Int
    let api: String
    let ext: String?
    let extDict: [String: String]?
    let searchable: Bool
    let quickSearch: Bool
    let changeable: Bool
    let playerType: Int?
    let timeout: Int?
    let ua: String?
    let headers: [String: String]?
    let catPawOpenPath: String?

    init(
        key: String,
        name: String,
        type: Int,
        api: String,
        ext: String? = nil,
        extDict: [String: String]? = nil,
        searchable: Bool = true,
        quickSearch: Bool = false,
        changeable: Bool = true,
        playerType: Int? = nil,
        timeout: Int? = nil,
        ua: String? = nil,
        headers: [String: String]? = nil,
        catPawOpenPath: String? = nil
    ) {
        self.key = key
        self.name = name
        self.type = type
        self.api = api
        self.ext = ext
        self.extDict = extDict
        self.searchable = searchable
        self.quickSearch = quickSearch
        self.changeable = changeable
        self.playerType = playerType
        self.timeout = timeout
        self.ua = ua
        self.headers = headers
        self.catPawOpenPath = catPawOpenPath
    }

    /// 自动推断该站点在 iOS 端的执行引擎类型
    var capability: SiteCapability {
        if let path = catPawOpenPath, !path.isEmpty {
            return .catPawOpen
        }
        if type == 0 || type == 1 {
            return .cms
        }
        let lowerApi = api.lowercased()
        let lowerKey = key.lowercased()
        let lowerName = name.lowercased()

        if lowerApi.hasPrefix("/spider/") {
            return .catPawOpen
        }
        if lowerApi.contains("drpy") || lowerApi.hasSuffix(".js") || (ext?.lowercased().hasSuffix(".js") == true) {
            return .drpyJS
        }
        if type == 4 || lowerApi.contains("t4") {
            return .t4Remote
        }
        // 网盘与盘搜类站点由原生网盘/盘搜模块接管
        let cloudKeywords = ["wogg", "seedhub", "mydrive", "zps", "ypanso", "bpanso", "kkss", "uuss", "quark", "uc", "ali", "pan", "盘", "玩偶", "云盘", "聚剧", "抠搜", "优汐"]
        if cloudKeywords.contains(where: { lowerApi.contains($0) || lowerKey.contains($0) || lowerName.contains($0) }) {
            return .cloudNative
        }
        if lowerApi.contains("bili") {
            return .bilibili
        }
        return .jarUnsupported
    }

    /// 是否为豆瓣片单推荐站（仅作海报推荐墙，点击影片直接触发全站聚合搜索，不请求 detail）
    var isDoubanSite: Bool {
        let k = key.lowercased()
        let a = api.lowercased()
        let p = (catPawOpenPath ?? "").lowercased()
        return name.contains("豆瓣") || k.contains("douban") || a.contains("douban") || p.contains("douban") || k.contains("doudou")
    }

    /// 是否为非影视公告/日期占位条目（切源列表自动隐藏）
    var isNoticePlaceholder: Bool {
        let lowerName = name.lowercased()
        let lowerKey = key.lowercased()
        let noticeKeywords = [
            "日期:", "日期：", "请勿信", "视频中任何广告", "勿信广告", "更新日期", "公告", "公众号", "防失联"
        ]
        if noticeKeywords.contains(where: { name.contains($0) || lowerName.contains($0) }) {
            return true
        }
        if lowerKey == "cc" && name.contains("广告") {
            return true
        }
        // 类似 "20260412" 纯日期占位名
        if name.range(of: #"^(?:日期[:：]?)?\s*20\d{6}"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// 是否为 CatPawOpen 本地配置中心站点（如「配置|中心」）
    var isConfigCenterSite: Bool {
        let k = key.lowercased()
        let p = (catPawOpenPath ?? "").lowercased()
        return (name.contains("配置") && name.contains("中心")) ||
               k.contains("wexconfig") ||
               p.contains("wexconfig") ||
               p.contains("/config")
    }

    /// 是否参与全站并发聚合搜索（严格过滤不可搜、豆瓣、配置中心、我的网盘、推送、公告占位）
    var isSearchEligible: Bool {
        guard searchable && capability.isSupportedOniOS else { return false }
        if isDoubanSite || isNoticePlaceholder || isConfigCenterSite { return false }
        let k = key.lowercased()
        if name.contains("我的云盘") || name.contains("我的网盘") || name.contains("手机") && name.contains("推送") ||
           k.contains("mydrive") || k.contains("push_agent") {
            return false
        }
        return true
    }
}

struct TVBoxLiveSource: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(name)-\(url)" }
    let name: String
    let type: Int
    let url: String
    let ua: String?
    let playerType: Int?
    let timeout: Int?
    let epg: String?
}

struct TVBoxParse: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(name)-\(url)" }
    let name: String
    let type: Int
    let url: String
}

// MARK: - 影视目录、搜索与详情模型

struct VideoCategory: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
}

struct VideoItem: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let siteKey: String
    let siteName: String
    let title: String
    let posterURL: String
    let remarks: String
    let rating: String?
    let year: String?
    let area: String?
    let category: String?
    let summary: String?
    let latencyMs: Int?
    let resolutionTag: String?

    init(
        id: String,
        siteKey: String,
        siteName: String,
        title: String,
        posterURL: String = "",
        remarks: String = "",
        rating: String? = nil,
        year: String? = nil,
        area: String? = nil,
        category: String? = nil,
        summary: String? = nil,
        latencyMs: Int? = nil,
        resolutionTag: String? = nil
    ) {
        self.id = id
        self.siteKey = siteKey
        self.siteName = siteName
        self.title = title
        self.posterURL = posterURL
        self.remarks = remarks
        self.rating = rating
        self.year = year
        self.area = area
        self.category = category
        self.summary = summary
        self.latencyMs = latencyMs
        self.resolutionTag = resolutionTag
    }
}

struct VideoEpisode: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(name)-\(url)" }
    let name: String
    let url: String
}

struct VideoPlayRoute: Identifiable, Codable, Equatable, Hashable {
    var id: String { name }
    let name: String
    let episodes: [VideoEpisode]
}

struct VideoDetail: Identifiable, Codable, Equatable {
    let id: String
    let siteKey: String
    let siteName: String
    let title: String
    let posterURL: String
    let remarks: String
    let year: String
    let area: String
    let actor: String
    let director: String
    let synopsis: String
    let routes: [VideoPlayRoute]
}

// MARK: - 直播频道模型

struct LiveChannel: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(group)-\(name)-\(url)" }
    let name: String
    let group: String
    let url: String
    let logo: String?
    let ua: String?
}

// MARK: - 播放历史与收藏

struct WatchHistoryItem: Identifiable, Codable, Equatable {
    var id: String { "\(siteKey)::\(vodId)" }
    let siteKey: String
    let siteName: String
    let vodId: String
    let title: String
    let posterURL: String
    let routeName: String
    let episodeName: String
    let episodeURL: String
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date
}

struct FavoriteItem: Identifiable, Codable, Equatable {
    var id: String { "\(siteKey)::\(vodId)" }
    let siteKey: String
    let siteName: String
    let vodId: String
    let title: String
    let posterURL: String
    let remarks: String
    let addedAt: Date
}
