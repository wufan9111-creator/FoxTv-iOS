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

/// 聚合搜索左侧 4 大分类（每个可搜站点归属唯一）
enum SearchCategory: String, CaseIterable, Identifiable, Hashable {
    case movies = "影视"
    case animeDrama = "动漫剧"
    case live = "直播"
    case music = "音乐"

    var id: String { rawValue }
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

    /// 是否为非影视公告/日期占位条目（纯字符判断，零正则编译开销）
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
        // 纯字符前缀判断类似 "20260412" 的日期占位名（不编译正则表达式）
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("20") && trimmed.count >= 8 {
            let prefix8 = trimmed.prefix(8)
            if prefix8.allSatisfy({ $0 >= "0" && $0 <= "9" }) {
                return true
            }
        }
        return false
    }

    /// 是否需要彻底过滤（切源面板不显示，也不参与聚合搜索，共 21 类/站）
    var isFilteredOutSite: Bool {
        if isNoticePlaceholder { return true }
        let k = key.lowercased()
        let p = (catPawOpenPath ?? "").lowercased()
        let n = name.lowercased()

        // 1. 系统占位：推送
        if name.contains("推送") || k.contains("push") || p.contains("push") {
            return true
        }
        // 2. 不用的专属网盘：移动|4K、115|分享、盘迷|4K
        let blockedPanNames = ["移动|4k", "115|分享", "盘迷|4k"]
        let blockedPanCodes = ["yidong4k", "fake115share", "pan123ziyuan"]
        if blockedPanNames.contains(where: { n.contains($0) }) ||
           blockedPanCodes.contains(where: { k.contains($0) || p.contains($0) }) {
            return true
        }
        // 3. 戏曲 / 电台 / 舞蹈 / 舞曲（含梨园|戏曲、蜻蜓|电台、糖豆|舞蹈、轮回|舞曲、哔哩|戏曲）
        let blockedCulture = ["戏曲", "电台", "舞蹈", "舞曲"]
        if blockedCulture.contains(where: { name.contains($0) }) {
            return true
        }
        // 4. 听书（悦听|听书、小马|听书、小红|听书）
        if name.contains("听书") {
            return true
        }
        // 5. 少儿 / 课堂教育（兔兔|少儿、宝宝|少儿、贝瓦|少儿、少儿|教育、小学|课堂、初中|课堂、高中|教育）
        if name.contains("少儿") || name.contains("课堂") || name.contains("高中|教育") {
            return true
        }
        // 6. B站非影视杂项：哔哩|歌曲（保留哔哩|影视与哔哩|合集）
        if name.contains("哔哩") && name.contains("歌曲") {
            return true
        }
        return false
    }

    /// 盘搜兜底站点：仅从切源面板隐藏，保留后台参与聚合搜索（5 个）
    var isHiddenPanSearchSite: Bool {
        if isFilteredOutSite { return false }
        let k = key.lowercased()
        let p = (catPawOpenPath ?? "").lowercased()
        if name.hasPrefix("搜索|") || name.hasPrefix("搜索┃") {
            return true
        }
        let searchNames = ["搜索|百度", "搜索|盘搜", "搜索|九七", "搜索|泽索", "搜索|全盘"]
        if searchNames.contains(where: { name.contains($0) }) {
            return true
        }
        if k.contains("soai") || p.contains("soai") || k.contains("sokaka") || p.contains("sokaka") {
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

    /// 是否为网盘 4K 站（含我的|网盘与主力 4K 网盘站）
    var isCloudPanSite: Bool {
        if isDoubanSite || isConfigCenterSite || isHiddenPanSearchSite { return false }
        let k = key.lowercased()
        let p = (catPawOpenPath ?? "").lowercased()
        let n = name.lowercased()
        let nameKeywords = ["4k", "网盘", "云盘", "玩偶", "多多", "虎斑", "木偶", "蜡笔", "快映", "花卷", "观影", "七味", "立播", "片库", "蜗牛", "原盘", "剧透", "盘", "夸克", "优汐", "聚剧", "二小", "雷鲸", "海绵", "闪电", "小米", "欧哥"]
        let codeKeywords = ["wogg", "mogg", "labi", "huban", "duoduo", "kuaiying", "huajuan", "pan", "quark", "uc", "ali", "baidu", "115", "123", "tianyi", "seedhub", "mydrive", "cloud", "drive"]
        if nameKeywords.contains(where: { n.contains($0) }) { return true }
        if codeKeywords.contains(where: { k.contains($0) || p.contains($0) }) { return true }
        return false
    }

    /// 切源面板 9 级精准分组顺序：
    /// 0 豆瓣|首页 → 1 配置|中心 → 2 秒播/采集影视站 → 3 游戏/综合直播 → 4 体育 → 5 动漫 → 6 漫剧/短剧 → 7 音乐 → 8 哔哩哔哩 → 9 我的|网盘 → 10 主力网盘 4K 站
    var pickerSortOrder: Int {
        if isDoubanSite { return 0 }
        if isConfigCenterSite { return 1 }
        if isCloudPanSite {
            return (name.contains("我的") && (name.contains("网盘") || name.contains("云盘"))) ? 9 : 10
        }
        let n = name.lowercased()
        if name.contains("漫剧") || name.contains("短漫") || name.contains("短剧") { return 6 }
        if name.contains("动漫") { return 5 }
        if name.contains("体育") || name.contains("看球") || n.contains("wwe") { return 4 }
        if name.contains("直播") { return 3 }
        if name.contains("音乐") { return 7 }
        if name.contains("哔哩") || n.contains("bili") { return 8 }
        return 2
    }

    /// 聚合搜索所属大类（确保每个可搜站点归属唯一）
    /// - 影视：秒播/采集(2) + 哔哩影视/合集(8) + 主力 4K 网盘(10) + 后台盘搜兜底
    /// - 动漫剧：动漫(5) + 漫剧/短剧(6)
    /// - 直播：直播(3) + 体育(4)
    /// - 音乐：音乐(7)
    var searchCategory: SearchCategory {
        if isHiddenPanSearchSite { return .movies }
        switch pickerSortOrder {
        case 5, 6: return .animeDrama
        case 3, 4: return .live
        case 7: return .music
        default: return .movies
        }
    }

    /// 是否参与全站并发聚合搜索（剔除彻底过滤站、豆瓣、配置中心、我的网盘；保留 5 个盘搜兜底站）
    var isSearchEligible: Bool {
        guard searchable && capability.isSupportedOniOS else { return false }
        if isFilteredOutSite || isDoubanSite || isConfigCenterSite { return false }
        let k = key.lowercased()
        if name.contains("我的|网盘") || name.contains("我的云盘") || name.contains("我的网盘") || k.contains("mydrive") {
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

    /// 是否明确标注为低于 1080P 的低画质资源（未标清晰度的秒播源返回 false，避免误杀）
    var isLowQuality: Bool {
        let combined = "\(remarks) \(resolutionTag ?? "")".uppercased()
        if combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        // 若同时明确含 4K / 2160 / 1080 / 原画 / 蓝光，不判低画质
        if combined.contains("4K") || combined.contains("2160") || combined.contains("1080") ||
           combined.contains("原画") || combined.contains("蓝光") {
            return false
        }
        let chineseLowKeywords = ["抢先", "枪版", "标清", "流畅", "360P", "480P", "720P"]
        if chineseLowKeywords.contains(where: { combined.contains($0) }) {
            return true
        }
        // 英文缩写 TC / TS / CAM 需用非字母边界匹配，避免误伤普通英文单词
        let pattern = #"(?:^|[^A-Z])(TC|TS|CAM|HDCAM|HDTC|HDTS)(?:[^A-Z]|$)"#
        if combined.range(of: pattern, options: .regularExpression) != nil {
            return true
        }
        return false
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
