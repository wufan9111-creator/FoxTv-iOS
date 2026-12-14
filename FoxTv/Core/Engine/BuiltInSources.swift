import Foundation

/// 预设订阅源条目（唐三 3 个 iOS 专用 CatPawOpen 猫源）
struct PresetSubscription: Identifiable, Hashable {
    var id: String { url }
    let name: String
    let url: String
    let subtitle: String
}

/// 内置主力猫源与电视直播清单
/// 核心架构：以 CatPawOpen 猫源（主源一及备用线路）为唯一影视/秒播/4K网盘/虎牙斗鱼/体育/音乐数据引擎 + 内置 5 路 M3U 电视直播
enum BuiltInSources {

    static let defaultCatPawURL = "http://wexfnw:wexfnw@cat.xn--4kq62z5rby2qupq9ub.top/index.js.md5"

    /// 内置默认可选订阅源
    static let presetSubscriptions: [PresetSubscription] = [
        PresetSubscription(
            name: "主源一",
            url: "http://wexfnw:wexfnw@cat.xn--4kq62z5rby2qupq9ub.top/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源 · 主线路"
        ),
        PresetSubscription(
            name: "主源一（备用一）",
            url: "http://wexfnw:wexfnw@cat.999888987.xyz/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源 · 备用线路一"
        ),
        PresetSubscription(
            name: "主源一（备用二）",
            url: "http://wexfnw:wexfnw@cat.999888123.xyz/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源 · 备用线路二"
        )
    ]

    /// 电视直播域名 hosts 映射
    static let defaultHosts: [String: String] = [
        "fiizvfck.top": "cmcc.vvvv.ee",
        "sub.ottiptv.cc": "cmcc.vvvv.ee"
    ]

    /// 内置 5 路 M3U 电视直播源
    static let defaultLives: [TVBoxLiveSource] = [
        TVBoxLiveSource(
            name: "综合",
            type: 0,
            url: "http://193.123.86.190:14888/TV/iptv.php",
            ua: "bingcha/1.1 (mianfeifenxiang)",
            playerType: 2,
            timeout: 15,
            epg: nil
        ),
        TVBoxLiveSource(
            name: "Kimentanm",
            type: 0,
            url: "https://ghproxy.net/https://raw.githubusercontent.com/Kimentanm/aptv/master/m3u/iptv.m3u",
            ua: nil,
            playerType: 2,
            timeout: 15,
            epg: nil
        ),
        TVBoxLiveSource(
            name: "虎牙一起看",
            type: 0,
            url: "https://sub.ottiptv.cc/huyayqk.m3u",
            ua: "okHttp/Mod-1.5.0.0",
            playerType: 2,
            timeout: 10,
            epg: nil
        ),
        TVBoxLiveSource(
            name: "斗鱼一起看",
            type: 0,
            url: "https://sub.ottiptv.cc/douyuyqk.m3u",
            ua: "okHttp/Mod-1.5.0.0",
            playerType: 2,
            timeout: 10,
            epg: nil
        ),
        TVBoxLiveSource(
            name: "YY轮播",
            type: 0,
            url: "https://sub.ottiptv.cc/yylunbo.m3u",
            ua: "okHttp/Mod-1.5.0.0",
            playerType: 2,
            timeout: 10,
            epg: nil
        )
    ]

    /// 不再内置失效的 drpy2 占位站点，全部影视/直播/网盘/体育/音乐站点由 CatPawOpen 猫源驱动
    static let defaultSites: [TVBoxSite] = []

    static func defaultConfig() -> TVBoxConfig {
        TVBoxConfig(
            sites: defaultSites,
            lives: defaultLives,
            hosts: defaultHosts
        )
    }

    /// 合并外部猫源/订阅站点与内置电视直播及 hosts（不再合并失效 drpy2 源）
    static func mergeWithExternal(_ external: TVBoxConfig) -> TVBoxConfig {
        var mergedSites: [TVBoxSite] = []
        var seenKeys = Set<String>()
        var seenApis = Set<String>()

        for site in external.sites where site.capability == .catPawOpen || site.capability == .cms {
            let apiKey = "\(site.api)|\(site.ext ?? "")|\(site.catPawOpenPath ?? "")"
            if seenKeys.insert(site.key).inserted && seenApis.insert(apiKey).inserted {
                mergedSites.append(site)
            }
        }

        var mergedHosts = defaultHosts
        for (k, v) in external.hosts {
            mergedHosts[k] = v
        }
        let mergedLives = external.lives.isEmpty ? defaultLives : external.lives

        return TVBoxConfig(
            spider: external.spider,
            wallpaper: external.wallpaper,
            logo: external.logo,
            sites: mergedSites,
            lives: mergedLives,
            hosts: mergedHosts,
            parses: external.parses
        )
    }
}
