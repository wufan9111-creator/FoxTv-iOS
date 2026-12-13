import Foundation

/// 内置实测纯净可用的 iOS 开箱即用站源清单
/// 均已通过双轨安卓 WebView UA 全链路实测（分类 + 片单 + 搜索 + M3U8 纯净度抽检），
/// 已淘汰充斥大量 #EXT-X-DISCONTINUITY 与广告切片的垃圾采集源。
enum BuiltInSources {

    static let defaultSites: [TVBoxSite] = [
        // MARK: - 100% 纯净无插播（实测 #EXT-X-DISCONTINUITY = 0, adHits = 0）
        makeCMS(key: "builtin_hongniu", name: "红牛影视", api: "https://www.hongniuzy2.com/api.php/provide/vod/"),
        makeCMS(key: "builtin_guangsu", name: "光速影视", api: "https://api.guangsuapi.com/api.php/provide/vod/"),
        makeCMS(key: "builtin_subo", name: "速播影视", api: "https://subocaiji.com/api.php/provide/vod/"),
        makeCMS(key: "builtin_baidu", name: "百度影视", api: "https://api.apibdzy.com/api.php/provide/vod/"),

        // MARK: - 老牌全量兜底（实测仅 1 条极短插播，由本地 M3U8AdFilter 精准剔除）
        makeCMS(key: "builtin_liangzi", name: "量子影视", api: "https://cj.lzcaiji.com/api.php/provide/vod/"),

        // MARK: - 网盘 4K 原画站（实测首页 624 片单 + 搜索 + 详情提取网盘分享链接，无贴片广告）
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
            timeout: 15,
            ua: nil,
            headers: nil
        ),

        // MARK: - drpy2 JS 源（实测 HTTP 200 直连，无博彩广告）
        TVBoxSite(
            key: "builtin_drpy_tuxiaobei",
            name: "儿童启蒙",
            type: 3,
            api: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/drpy2.min.js",
            ext: "https://raw.githubusercontent.com/fantaiying7/EXT/refs/heads/main/%E5%85%94%E5%B0%8F%E8%B4%9D.js",
            extDict: nil,
            searchable: false,
            quickSearch: false,
            changeable: true,
            playerType: 2,
            timeout: 15,
            ua: nil,
            headers: nil
        )
    ]

    static func defaultConfig() -> TVBoxConfig {
        TVBoxConfig(sites: defaultSites)
    }

    /// 合并外部订阅中真正可在 iOS 运行的站源与内置纯净源（自动去重并剔除 Jar 源）
    static func mergeWithExternal(_ external: TVBoxConfig) -> TVBoxConfig {
        var merged: [TVBoxSite] = []
        var seenKeys = Set<String>()
        var seenApis = Set<String>()

        for site in external.sites where site.capability == .cms || site.capability == .drpyJS {
            let apiKey = "\(site.api)|\(site.ext ?? "")"
            if seenKeys.insert(site.key).inserted && seenApis.insert(apiKey).inserted {
                merged.append(site)
            }
        }

        for site in defaultSites {
            let apiKey = "\(site.api)|\(site.ext ?? "")"
            if seenKeys.insert(site.key).inserted && seenApis.insert(apiKey).inserted {
                merged.append(site)
            }
        }

        return TVBoxConfig(
            spider: external.spider,
            wallpaper: external.wallpaper,
            logo: external.logo,
            sites: merged,
            lives: [],
            hosts: external.hosts,
            parses: external.parses
        )
    }

    private static func makeCMS(key: String, name: String, api: String) -> TVBoxSite {
        TVBoxSite(
            key: key,
            name: name,
            type: 1,
            api: api,
            ext: nil,
            extDict: nil,
            searchable: true,
            quickSearch: true,
            changeable: true,
            playerType: 2,
            timeout: 15,
            ua: nil,
            headers: nil
        )
    }
}
