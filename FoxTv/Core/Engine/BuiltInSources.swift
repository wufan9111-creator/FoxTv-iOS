import Foundation

/// 预设订阅源条目（唐三 3 个 iOS 专用 CatPawOpen 接口 + 饭太硬主配置）
struct PresetSubscription: Identifiable, Hashable {
    var id: String { url }
    let name: String
    let url: String
    let subtitle: String
}

/// 内置主力站源与预设订阅清单
/// 主力生态：CatPawOpen 猫源（唐三主用源二） + 原生网盘 4K + 饭太硬 P0（5 路直播、hosts、虎牙/斗鱼 drpy2）
enum BuiltInSources {

    static let defaultCatPawURL = "http://wexfnw:wexfnw@cat.xn--4kq62z5rby2qupq9ub.top/index.js.md5"

    /// 内置默认可选订阅源
    static let presetSubscriptions: [PresetSubscription] = [
        PresetSubscription(
            name: "主用源二（一）",
            url: "http://wexfnw:wexfnw@cat.xn--4kq62z5rby2qupq9ub.top/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源（主力线路一）"
        ),
        PresetSubscription(
            name: "主用源二（二）",
            url: "http://wexfnw:wexfnw@cat.999888987.xyz/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源（备用线路二）"
        ),
        PresetSubscription(
            name: "主用源二（三）",
            url: "http://wexfnw:wexfnw@cat.999888123.xyz/index.js.md5",
            subtitle: "唐三 iOS 专用 CatPawOpen 猫源（备用线路三）"
        ),
        PresetSubscription(
            name: "饭太硬主配置",
            url: AppSettings.defaultFTYConfigURL,
            subtitle: "饭太硬 P0（5 路直播、hosts、drpy2 与原生网盘映射）"
        )
    ]

    /// 饭太硬 P0 默认 hosts 域名映射
    static let defaultHosts: [String: String] = [
        "fiizvfck.top": "cmcc.vvvv.ee",
        "sub.ottiptv.cc": "cmcc.vvvv.ee"
    ]

    /// 饭太硬 P0 默认 5 路直播源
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

    /// 极简内置基础站源：仅保留原生网盘 4K（多多云盘）+ 饭太硬 P0 drpy2（虎牙/斗鱼）
    static let defaultSites: [TVBoxSite] = [
        TVBoxSite(
            key: "builtin_duoduo_pan",
            name: "多多云盘",
            type: 3,
            api: "pan_html_native",
            ext: "https://tv.yydsys.top",
            extDict: ["siteUrl": "https://tv.yydsys.top"],
            searchable: true,
            quickSearch: true,
            changeable: true,
            playerType: 2,
            timeout: 15
        ),
        TVBoxSite(
            key: "builtin_drpy_huya",
            name: "虎牙直播",
            type: 3,
            api: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/drpy2.min.js",
            ext: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/%E8%99%8E%E7%89%99.js",
            searchable: true,
            quickSearch: false,
            changeable: false,
            playerType: 2,
            timeout: 12
        ),
        TVBoxSite(
            key: "builtin_drpy_douyu",
            name: "斗鱼直播",
            type: 3,
            api: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/drpy2.min.js",
            ext: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/%E6%96%97%E9%B1%BC%E7%9B%B4%E6%92%AD.js",
            searchable: true,
            quickSearch: false,
            changeable: false,
            playerType: 2,
            timeout: 12
        )
    ]

    static func defaultConfig() -> TVBoxConfig {
        TVBoxConfig(
            sites: defaultSites,
            lives: defaultLives,
            hosts: defaultHosts
        )
    }

    /// 合并外部订阅（CatPawOpen 猫源或饭太硬 TVBox 配置）中 iOS 可用站点、直播与 hosts
    static func mergeWithExternal(_ external: TVBoxConfig) -> TVBoxConfig {
        var mergedSites: [TVBoxSite] = []
        var seenKeys = Set<String>()
        var seenApis = Set<String>()

        for site in external.sites where site.capability.isSupportedOniOS {
            // 饭太硬配置中的网盘类站点（玩偶、聚剧四盘、盘搜、易搜、盘她、盘他、抠抠、优汐、我的云盘）映射到原生网盘 4K 引擎
            let normalizedSite: TVBoxSite
            if site.capability == .cloudNative && site.api.hasPrefix("csp_") {
                var extDict = site.extDict ?? [:]
                if extDict["siteUrl"] == nil {
                    extDict["siteUrl"] = "https://tv.yydsys.top"
                }
                normalizedSite = TVBoxSite(
                    key: site.key,
                    name: site.name,
                    type: 3,
                    api: "pan_html_native",
                    ext: extDict["siteUrl"],
                    extDict: extDict,
                    searchable: true,
                    quickSearch: site.quickSearch,
                    changeable: true,
                    playerType: 2,
                    timeout: 15,
                    ua: site.ua,
                    headers: site.headers
                )
            } else {
                normalizedSite = site
            }

            let apiKey = "\(normalizedSite.api)|\(normalizedSite.ext ?? "")|\(normalizedSite.catPawOpenPath ?? "")"
            if seenKeys.insert(normalizedSite.key).inserted && seenApis.insert(apiKey).inserted {
                mergedSites.append(normalizedSite)
            }
        }

        // 追加极简内置基础源（多多云盘 + 虎牙/斗鱼 drpy2，避免重复）
        for site in defaultSites {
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
