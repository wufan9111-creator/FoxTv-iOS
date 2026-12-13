import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings
    @Published var configURL: String
    @Published var config: TVBoxConfig
    @Published var activeSiteKey: String?
    @Published var isLoadingConfig: Bool = false
    @Published var configError: String?

    @Published var watchHistory: [WatchHistoryItem] = []
    @Published var favorites: [FavoriteItem] = []
    @Published var cloudAccounts: [CloudAccount] = []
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

        self.configURL = ud.string(forKey: configURLKey) ?? BuiltInSources.defaultCatPawURL
        self.activeSiteKey = ud.string(forKey: activeSiteKeyStorage)

        // 优先加载已缓存的合并配置，否则开箱即用内置实测站源
        if let data = ud.data(forKey: cachedConfigKey),
           let decoded = try? JSONDecoder().decode(TVBoxConfig.self, from: data),
           !decoded.sites.isEmpty {
            self.config = decoded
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

        self.cloudAccounts = CloudDriveService.shared.allAccounts()

        DualTrackNetwork.shared.update(settings: self.settings, hosts: self.config.hosts)
        LocalProxyServer.shared.startIfNeeded()
    }

    /// 所有真正在 iOS 端可用的站点列表（自动过滤日期/广告公告占位条目）
    var usableSites: [TVBoxSite] {
        config.sites.filter { $0.capability.isSupportedOniOS && !$0.isNoticePlaceholder }
    }

    var activeSite: TVBoxSite? {
        let list = usableSites
        if let key = activeSiteKey, let found = list.first(where: { $0.key == key }) {
            return found
        }
        return list.first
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

            if activeSiteKey == nil || !(merged.sites.contains { $0.key == activeSiteKey }) {
                if let first = merged.sites.first {
                    selectSite(first)
                }
            }
        } catch {
            self.configError = error.localizedDescription
        }
    }

    func resetToBuiltInSources() {
        config = BuiltInSources.defaultConfig()
        UserDefaults.standard.removeObject(forKey: cachedConfigKey)
        if let first = config.sites.first {
            selectSite(first)
        }
    }

    func refreshCloudAccounts() {
        cloudAccounts = CloudDriveService.shared.allAccounts()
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
        Task { await DrpyJSEngine.shared.clearCache() }
    }

    func checkForUpdatesIfNeeded() async {
        guard settings.checkUpdatesOnLaunch, !settings.githubReleaseRepo.isEmpty else { return }
        availableUpdate = await UpdateChecker.checkLatestRelease(githubRepo: settings.githubReleaseRepo)
    }
}
