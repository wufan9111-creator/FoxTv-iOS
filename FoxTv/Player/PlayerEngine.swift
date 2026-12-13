import Foundation
import Combine

/// 播放上下文（支持影视剧集、短剧、直播频道、网盘 4K 原画）
struct PlaybackRequest: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let siteKey: String
    let siteName: String
    let vodId: String
    let posterURL: String
    let routes: [VideoPlayRoute]
    let initialRouteIndex: Int
    let initialEpisodeIndex: Int
    let customUA: String?
    let customHeaders: [String: String]?
    let isLive: Bool
    let isShortDrama: Bool

    init(
        title: String,
        siteKey: String = "",
        siteName: String = "",
        vodId: String = "",
        posterURL: String = "",
        routes: [VideoPlayRoute],
        initialRouteIndex: Int = 0,
        initialEpisodeIndex: Int = 0,
        customUA: String? = nil,
        customHeaders: [String: String]? = nil,
        isLive: Bool = false,
        isShortDrama: Bool = false
    ) {
        self.title = title
        self.siteKey = siteKey
        self.siteName = siteName
        self.vodId = vodId
        self.posterURL = posterURL
        self.routes = routes
        self.initialRouteIndex = initialRouteIndex
        self.initialEpisodeIndex = initialEpisodeIndex
        self.customUA = customUA
        self.customHeaders = customHeaders
        self.isLive = isLive
        self.isShortDrama = isShortDrama
    }
}

@MainActor
final class PlayerController: ObservableObject {
    @Published var request: PlaybackRequest
    @Published var currentRouteIndex: Int
    @Published var currentEpisodeIndex: Int
    @Published var activeKernel: ActivePlayerKernel
    @Published var resolvedStreamURL: URL?
    @Published var streamHeaders: [String: String] = [:]

    @Published var isPlaying: Bool = true
    @Published var isBuffering: Bool = true
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var playbackRate: Double = 1.0
    @Published var errorMessage: String?
    @Published var statusBanner: String?

    @Published var pendingSeekTime: Double?

    private weak var appState: AppState?
    private var loadTask: Task<Void, Never>?

    var currentRoute: VideoPlayRoute? {
        guard currentRouteIndex >= 0 && currentRouteIndex < request.routes.count else { return nil }
        return request.routes[currentRouteIndex]
    }

    var currentEpisode: VideoEpisode? {
        guard let route = currentRoute,
              currentEpisodeIndex >= 0 && currentEpisodeIndex < route.episodes.count else { return nil }
        return route.episodes[currentEpisodeIndex]
    }

    init(request: PlaybackRequest, appState: AppState) {
        self.request = request
        self.appState = appState
        self.currentRouteIndex = max(0, min(request.initialRouteIndex, max(0, request.routes.count - 1)))
        self.currentEpisodeIndex = max(0, request.initialEpisodeIndex)
        self.activeKernel = appState.settings.resolvedKernel
        self.playbackRate = appState.settings.defaultPlaybackRate
    }

    func startCurrentEpisode() {
        loadTask?.cancel()
        errorMessage = nil
        isBuffering = true
        currentTime = 0
        duration = 0

        guard let episode = currentEpisode else {
            errorMessage = "当前线路没有可播放的地址"
            isBuffering = false
            return
        }

        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveAndPrepare(episode: episode)
        }
    }

    private func resolveAndPrepare(episode: VideoEpisode) async {
        let settings = appState?.settings ?? AppSettings()
        var targetURLString = episode.url
        var headers: [String: String] = request.customHeaders ?? [:]

        // 0. 如果是 CatPawOpen 猫源或 drpy2 JS 源，且播放地址非直链，先调用对应引擎的 play 接口解析真实流地址
        if let site = appState?.config.sites.first(where: { $0.key == request.siteKey }),
           let route = currentRoute {
            if site.capability == .catPawOpen {
                statusBanner = "正在通过猫源解析播放地址..."
                if let resolved = try? await CatPawOpenRuntime.shared.resolvePlayURL(site: site, flag: route.name, id: episode.url) {
                    targetURLString = resolved.url
                    for (k, v) in resolved.headers { headers[k] = v }
                }
                statusBanner = nil
            } else if site.capability == .drpyJS && !episode.url.hasPrefix("http") {
                if let resolved = await DrpyJSEngine.shared.resolvePlayURL(site: site, flag: route.name, id: episode.url) {
                    targetURLString = resolved.url
                    for (k, v) in resolved.headers { headers[k] = v }
                }
            }
        }

        // 1. 如果是夸克/阿里/UC 分享链接，通过网盘模块转存并解析 4K 直链
        if CloudDriveService.shared.isCloudShareURL(targetURLString) {
            statusBanner = "正在解析网盘 4K 原画直链..."
            if let resolved = try? await CloudDriveService.shared.resolveDirectStream(from: targetURLString) {
                targetURLString = resolved.url.absoluteString
                for (k, v) in resolved.headers { headers[k] = v }
            }
            statusBanner = nil
        }

        guard let rawURL = DualTrackNetwork.shared.normalizedURL(from: targetURLString) else {
            errorMessage = "无效的播放地址"
            isBuffering = false
            return
        }

        // 2. 注入双轨 UA 与 Referer
        let mergedHeaders = DualTrackNetwork.shared.mediaHeaders(
            for: rawURL,
            siteUA: request.customUA,
            siteHeaders: headers
        )

        // 3. M3U8 去广告或网盘鉴权透传走本地代理
        let isM3U8 = rawURL.absoluteString.lowercased().contains(".m3u8")
        let needsCloudProxy = headers["Cookie"] != nil || headers["Authorization"] != nil

        let finalURL: URL
        if isM3U8 && settings.enableM3U8AdFilter && !request.isLive {
            finalURL = LocalProxyServer.shared.registerProxyURL(
                for: rawURL,
                headers: mergedHeaders,
                filterM3U8Ads: true
            )
            statusBanner = "已启用 M3U8 去广告代理"
        } else if needsCloudProxy {
            finalURL = LocalProxyServer.shared.registerProxyURL(
                for: rawURL,
                headers: mergedHeaders,
                filterM3U8Ads: false
            )
            statusBanner = "网盘 4K 本地代理已连接"
        } else {
            finalURL = rawURL
        }

        self.streamHeaders = mergedHeaders
        self.resolvedStreamURL = finalURL

        // 恢复观看进度或跳过片头
        if !request.isLive {
            if let saved = appState?.historyPosition(siteKey: request.siteKey, vodId: request.vodId, episodeURL: episode.url),
               saved > 5 {
                self.pendingSeekTime = saved
            } else if settings.skipIntroSeconds > 0 {
                self.pendingSeekTime = Double(settings.skipIntroSeconds)
            }
        }

        // 短暂显示提示后清除
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self.statusBanner = nil
        }
    }

    func switchKernel(to kernel: ActivePlayerKernel) {
        guard kernel != activeKernel else { return }
        let resumeAt = currentTime
        activeKernel = kernel
        appState?.settings.lastUsedKernel = kernel
        appState?.saveSettings()
        if resumeAt > 2 {
            pendingSeekTime = resumeAt
        }
        statusBanner = "已切换为 \(kernel.rawValue) 内核"
    }

    func selectEpisode(routeIndex: Int, episodeIndex: Int) {
        saveProgress()
        currentRouteIndex = routeIndex
        currentEpisodeIndex = episodeIndex
        startCurrentEpisode()
    }

    func handlePlaybackFailed(_ reason: String) {
        let settings = appState?.settings ?? AppSettings()
        // 自动换线逻辑（对标 iBox）
        if settings.autoSwitchRoute && currentRouteIndex + 1 < request.routes.count {
            currentRouteIndex += 1
            let nextRoute = request.routes[currentRouteIndex]
            currentEpisodeIndex = min(currentEpisodeIndex, max(0, nextRoute.episodes.count - 1))
            statusBanner = "当前线路异常，已自动切换至 \(nextRoute.name)"
            startCurrentEpisode()
            return
        }
        errorMessage = reason
        isBuffering = false
    }

    func handlePlaybackFinished() {
        saveProgress()
        let settings = appState?.settings ?? AppSettings()
        guard !request.isLive else { return }

        switch settings.playOrderMode {
        case .loopOne:
            pendingSeekTime = 0
            isPlaying = true
        case .sequential, .loopAll:
            guard settings.autoNextEpisode, let route = currentRoute else { return }
            if currentEpisodeIndex + 1 < route.episodes.count {
                currentEpisodeIndex += 1
                startCurrentEpisode()
            } else if settings.playOrderMode == .loopAll && !route.episodes.isEmpty {
                currentEpisodeIndex = 0
                startCurrentEpisode()
            }
        }
    }

    func seek(to seconds: Double) {
        pendingSeekTime = max(0, seconds)
        currentTime = max(0, seconds)
    }

    func saveProgress() {
        guard !request.isLive,
              let episode = currentEpisode,
              let route = currentRoute,
              currentTime > 3 else { return }
        appState?.recordWatchHistory(WatchHistoryItem(
            siteKey: request.siteKey,
            siteName: request.siteName,
            vodId: request.vodId,
            title: request.title,
            posterURL: request.posterURL,
            routeName: route.name,
            episodeName: episode.name,
            episodeURL: episode.url,
            positionSeconds: currentTime,
            durationSeconds: duration,
            updatedAt: Date()
        ))
    }
}
