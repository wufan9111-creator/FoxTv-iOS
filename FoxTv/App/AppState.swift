import Foundation
import SwiftUI
import WebKit
import Security

@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings
    @Published var configURL: String
    @Published var config: TVBoxConfig
    @Published var activeSiteKey: String?
    @Published private(set) var usableSites: [TVBoxSite] = []
    @Published private(set) var searchableSites: [TVBoxSite] = []
    @Published private(set) var activeSite: TVBoxSite?
    @Published var isLoadingConfig: Bool = false
    @Published var configError: String?

    @Published var watchHistory: [WatchHistoryItem] = []
    @Published var favorites: [FavoriteItem] = []
    @Published var cachedDoubanVideos: [VideoItem] = []
    @Published var availableUpdate: AppReleaseInfo?

    @Published var activePlayback: PlaybackRequest?

    private let settingsKey = "foxtv.settings.v1"
    private let configURLKey = "foxtv.configURL.v1"
    private let cachedConfigKey = "foxtv.cachedConfig.v2"
    private let activeSiteKeyStorage = "foxtv.activeSiteKey.v1"
    private let historyKey = "foxtv.history.v1"
    private let favoritesKey = "foxtv.favorites.v1"

    init() {
        let ud = UserDefaults.standard
        if let data = ud.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }

        // 若本地缓存曾选中旧的饭太硬地址或非法地址，自动回退到「主源一」
        let savedURL = ud.string(forKey: configURLKey) ?? BuiltInSources.defaultCatPawURL
        let lowerSaved = savedURL.lowercased()
        if lowerSaved.contains("xn--sss604efuw") || savedURL.contains("饭太硬") || !CatPawOpenRuntime.isCatPawURL(savedURL) {
            self.configURL = BuiltInSources.defaultCatPawURL
            ud.set(BuiltInSources.defaultCatPawURL, forKey: configURLKey)
        } else {
            self.configURL = savedURL
        }
        self.activeSiteKey = ud.string(forKey: activeSiteKeyStorage)

        // 优先加载已缓存的猫源配置（自动剔除遗留的 drpy2 占位源），否则初始化默认配置待启动拉取主源一
        if let data = ud.data(forKey: cachedConfigKey),
           let decoded = try? JSONDecoder().decode(TVBoxConfig.self, from: data),
           decoded.sites.contains(where: { $0.capability == .catPawOpen }) {
            let cleanedSites = decoded.sites.filter { $0.capability == .catPawOpen || $0.capability == .cms }
            self.config = TVBoxConfig(
                spider: decoded.spider,
                wallpaper: decoded.wallpaper,
                logo: decoded.logo,
                sites: cleanedSites,
                lives: decoded.lives.isEmpty ? BuiltInSources.defaultLives : decoded.lives,
                hosts: decoded.hosts.isEmpty ? BuiltInSources.defaultHosts : decoded.hosts,
                parses: decoded.parses
            )
        } else {
            self.config = BuiltInSources.defaultConfig()
        }

        if let data = ud.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryItem].self, from: data) {
            self.watchHistory = decoded
        }
        if let data = ud.data(forKey: favoritesKey),
           let decoded = try? JSONDecoder().decode([FavoriteItem].self, from: data) {
            self.favorites = decoded
        }

        // 启动时同步读取本地「豆瓣|首页」片单缓存，实现开屏秒出片单
        if let cacheURL = Self.doubanCacheFileURL,
           let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([VideoItem].self, from: data) {
            self.cachedDoubanVideos = decoded
        }

        DualTrackNetwork.shared.update(settings: self.settings, hosts: self.config.hosts)
        LocalProxyServer.shared.startIfNeeded()
        rebuildSiteCaches()
    }

    /// O(1) 缓存重建：仅在 init / 切换订阅 / 切换站点时执行一次，
    /// 预计算每个站点的 pickerSortOrder，彻底杜绝渲染循环中在主线程重复过滤与排序导致 Watchdog 强杀。
    private func rebuildSiteCaches() {
        var visible: [(offset: Int, site: TVBoxSite, order: Int)] = []
        var searchable: [TVBoxSite] = []
        visible.reserveCapacity(config.sites.count)
        searchable.reserveCapacity(config.sites.count)

        for (idx, site) in config.sites.enumerated() {
            guard site.capability.isSupportedOniOS else { continue }
            if site.isFilteredOutSite { continue }

            if site.isSearchEligible {
                searchable.append(site)
            }
            if !site.isHiddenPanSearchSite {
                visible.append((offset: idx, site: site, order: site.pickerSortOrder))
            }
        }

        visible.sort { lhs, rhs in
            if lhs.order != rhs.order {
                return lhs.order < rhs.order
            }
            return lhs.offset < rhs.offset
        }

        let sortedUsable = visible.map(\.site)
        self.usableSites = sortedUsable
        self.searchableSites = searchable

        if let key = activeSiteKey, let found = sortedUsable.first(where: { $0.key == key }) {
            self.activeSite = found
        } else {
            self.activeSite = sortedUsable.first(where: { $0.isDoubanSite }) ?? sortedUsable.first
        }
    }

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        DualTrackNetwork.shared.update(settings: settings, hosts: config.hosts)
    }

    func selectSite(_ site: TVBoxSite) {
        activeSiteKey = site.key
        UserDefaults.standard.set(site.key, forKey: activeSiteKeyStorage)
        rebuildSiteCaches()
    }

    /// 启动时自动引导拉取默认主力猫源：主源一 → 失败自动回退备用一 → 备用二，杜绝空屏
    func bootstrapDefaultSourceIfNeeded() async {
        guard CatPawOpenRuntime.isAvailable else { return }
        if config.sites.contains(where: { $0.capability == .catPawOpen }) {
            return
        }

        // 构建去重后的有序尝试队列：优先当前已选猫源，再依次尝试主源一、备用一、备用二
        var candidates: [String] = []
        if CatPawOpenRuntime.isCatPawURL(configURL) {
            candidates.append(configURL)
        }
        for preset in BuiltInSources.presetSubscriptions {
            if !candidates.contains(preset.url) {
                candidates.append(preset.url)
            }
        }

        isLoadingConfig = true
        configError = nil
        var lastError: String?

        for candidateURL in candidates {
            do {
                let external = try await CatPawOpenRuntime.shared.fetchSubscription(from: candidateURL)
                let merged = BuiltInSources.mergeWithExternal(external)
                if merged.sites.contains(where: { $0.capability == .catPawOpen }) {
                    self.configURL = candidateURL
                    self.config = merged
                    UserDefaults.standard.set(candidateURL, forKey: configURLKey)
                    if let encoded = try? JSONEncoder().encode(merged) {
                        UserDefaults.standard.set(encoded, forKey: cachedConfigKey)
                    }
                    DualTrackNetwork.shared.updateHosts(merged.hosts)
                    rebuildSiteCaches()

                    if let douban = self.usableSites.first(where: { $0.isDoubanSite }) {
                        selectSite(douban)
                    } else if let first = self.usableSites.first {
                        selectSite(first)
                    }
                    self.configError = nil
                    self.isLoadingConfig = false
                    return
                }
            } catch {
                lastError = error.localizedDescription
            }
        }

        self.configError = lastError ?? "主源一及备用线路均连接失败，请检查网络后重试"
        self.isLoadingConfig = false
    }

    func importConfig(from urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isLoadingConfig = true
        configError = nil
        defer { isLoadingConfig = false }

        do {
            let external: TVBoxConfig
            if CatPawOpenRuntime.isCatPawURL(trimmed) {
                external = try await CatPawOpenRuntime.shared.fetchSubscription(from: trimmed)
            } else {
                external = try await TVBoxConfigParser.fetchAndParse(urlString: trimmed)
            }
            let merged = BuiltInSources.mergeWithExternal(external)
            self.configURL = trimmed
            self.config = merged
            UserDefaults.standard.set(trimmed, forKey: configURLKey)
            if let encoded = try? JSONEncoder().encode(merged) {
                UserDefaults.standard.set(encoded, forKey: cachedConfigKey)
            }
            DualTrackNetwork.shared.updateHosts(merged.hosts)
            await DrpyJSEngine.shared.clearCache()
            rebuildSiteCaches()

            // 切换订阅后：若存在「豆瓣|首页」优先默认选中，否则自动切换到新订阅下的首个可见站点
            if let douban = self.usableSites.first(where: { $0.isDoubanSite }) {
                selectSite(douban)
            } else if let first = self.usableSites.first {
                selectSite(first)
            }
        } catch {
            self.configError = error.localizedDescription
        }
    }

    func resetToBuiltInSources() {
        config = BuiltInSources.defaultConfig()
        UserDefaults.standard.removeObject(forKey: cachedConfigKey)
        rebuildSiteCaches()
        if let first = usableSites.first {
            selectSite(first)
        }
    }

    /// 一键清除所有网盘账号与登录状态（WKWebView Cookie/存储 + 猫源本地持久化配置 + 遗留 Keychain 凭证）
    func clearAllCloudAccountsAndWebData() async {
        // 清理遗留的 Keychain 项
        let secQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.foxtv.ios.clouddrive"
        ]
        SecItemDelete(secQuery as CFDictionary)

        // 清除 WKWebView 所有 Cookie 与本地存储
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        await dataStore.removeData(ofTypes: types, for: records)

        // 清除 CatPawOpen 本地 Profiles 持久化配置
        await CatPawOpenRuntime.shared.clearAllLocalProfiles()
    }

    func removeWatchHistory(at offsets: IndexSet) {
        watchHistory.remove(atOffsets: offsets)
        if let data = try? JSONEncoder().encode(watchHistory) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    func clearWatchHistory() {
        watchHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    func recordWatchHistory(_ item: WatchHistoryItem) {
        watchHistory.removeAll { $0.id == item.id }
        watchHistory.insert(item, at: 0)
        if watchHistory.count > 100 {
            watchHistory = Array(watchHistory.prefix(100))
        }
        if let data = try? JSONEncoder().encode(watchHistory) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    func historyPosition(siteKey: String, vodId: String, episodeURL: String) -> Double? {
        watchHistory.first {
            $0.siteKey == siteKey && $0.vodId == vodId && $0.episodeURL == episodeURL
        }?.positionSeconds
    }

    func toggleFavorite(_ item: FavoriteItem) {
        if let idx = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(item, at: 0)
        }
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesKey)
        }
    }

    func isFavorite(siteKey: String, vodId: String) -> Bool {
        favorites.contains { $0.siteKey == siteKey && $0.vodId == vodId }
    }

    func clearCaches() {
        URLCache.shared.removeAllCachedResponses()
        ImageMemoryCache.shared.removeAll()
        cachedDoubanVideos = []
        if let cacheURL = Self.doubanCacheFileURL {
            try? FileManager.default.removeItem(at: cacheURL)
        }
        Task { await DrpyJSEngine.shared.clearCache() }
    }

    /// 保存最新「豆瓣|首页」片单到本地 Caches，供下次冷启动秒出片单
    func saveDoubanCache(_ items: [VideoItem]) {
        guard !items.isEmpty else { return }
        cachedDoubanVideos = items
        guard let cacheURL = Self.doubanCacheFileURL,
              let data = try? JSONEncoder().encode(items) else { return }
        Task.detached(priority: .utility) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    private static var doubanCacheFileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("foxtv_douban_home_cache.json")
    }

    func checkForUpdatesIfNeeded() async {
        guard settings.checkUpdatesOnLaunch, !settings.githubReleaseRepo.isEmpty else { return }
        availableUpdate = await UpdateChecker.checkLatestRelease(githubRepo: settings.githubReleaseRepo)
    }
}
