import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings
    @Published var configURL: String
    @Published var config: TVBoxConfig?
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
    private let cachedConfigKey = "foxtv.cachedConfig.v1"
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

        self.configURL = ud.string(forKey: configURLKey) ?? AppSettings.defaultFTYConfigURL
        self.activeSiteKey = ud.string(forKey: activeSiteKeyStorage)

        if let data = ud.data(forKey: cachedConfigKey),
           let decoded = try? JSONDecoder().decode(TVBoxConfig.self, from: data) {
            self.config = decoded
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

        DualTrackNetwork.shared.update(settings: self.settings, hosts: self.config?.hosts)
        LocalProxyServer.shared.startIfNeeded()
    }

    var activeSite: TVBoxSite? {
        guard let sites = config?.sites, !sites.isEmpty else { return nil }
        if let key = activeSiteKey, let found = sites.first(where: { $0.key == key }) {
            return found
        }
        return sites.first(where: { $0.capability.isSupportedOniOS }) ?? sites.first
    }

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        DualTrackNetwork.shared.update(settings: settings, hosts: config?.hosts)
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
            let parsed = try await TVBoxConfigParser.fetchAndParse(urlString: trimmed)
            self.configURL = trimmed
            self.config = parsed
            UserDefaults.standard.set(trimmed, forKey: configURLKey)
            if let encoded = try? JSONEncoder().encode(parsed) {
                UserDefaults.standard.set(encoded, forKey: cachedConfigKey)
            }
            DualTrackNetwork.shared.updateHosts(parsed.hosts)
            await DrpyJSEngine.shared.clearCache()

            if activeSiteKey == nil || !(parsed.sites.contains { $0.key == activeSiteKey }) {
                if let first = parsed.sites.first(where: { $0.capability.isSupportedOniOS }) ?? parsed.sites.first {
                    selectSite(first)
                }
            }
        } catch {
            self.configError = error.localizedDescription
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
        Task { await DrpyJSEngine.shared.clearCache() }
    }

    func checkForUpdatesIfNeeded() async {
        guard settings.checkUpdatesOnLaunch, !settings.githubReleaseRepo.isEmpty else { return }
        availableUpdate = await UpdateChecker.checkLatestRelease(githubRepo: settings.githubReleaseRepo)
    }
}
