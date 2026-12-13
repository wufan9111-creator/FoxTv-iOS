import Foundation
import Combine

/// 播放上下文（支持影视剧集、直播频道、网盘 4K 原画、猫源多画质）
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
        isLive: Bool = false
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

    /// 当前剧集可选清晰度档位（默认自动优选原画/4K）
    @Published var qualityOptions: [QualityStreamOption] = []
    @Published var selectedQualityIndex: Int = 0

    @Published var isPlaying: Bool = true
    @Published var isBuffering: Bool = true {
        didSet {
            if !isBuffering {
                cancelLoadTimeout()
            }
        }
    }
    @Published var currentTime: Double = 0 {
        didSet {
            if currentTime > 0.5 {
                cancelLoadTimeout()
            }
        }
    }
    @Published var duration: Double = 0
    @Published var playbackRate: Double = 1.0
    @Published var errorMessage: String?
    @Published var statusBanner: String?

    @Published var pendingSeekTime: Double?

    private weak var appState: AppState?
    private var loadTask: Task<Void, Never>?
    private var loadTimeoutTask: Task<Void, Never>?
    private var triedKernels: Set<ActivePlayerKernel> = []
    private var rawResolvedHeaders: [String: String] = [:]

    var currentRoute: VideoPlayRoute? {
        guard currentRouteIndex >= 0 && currentRouteIndex < request.routes.count else { return nil }
        return request.routes[currentRouteIndex]
    }

    var currentEpisode: VideoEpisode? {
        guard let route = currentRoute,
              currentEpisodeIndex >= 0 && currentEpisodeIndex < route.episodes.count else { return nil }
        return route.episodes[currentEpisodeIndex]
    }

    var currentQualityLabel: String {
        guard selectedQualityIndex >= 0 && selectedQualityIndex < qualityOptions.count else { return "画质" }
        return qualityOptions[selectedQualityIndex].label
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
        cancelLoadTimeout()
        errorMessage = nil
        isBuffering = true
        currentTime = 0
        duration = 0
        qualityOptions = []
        selectedQualityIndex = 0
        triedKernels = []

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
        var isCloudOrCatPawStream = false

        // 0. CatPawOpen 猫源 / drpy2 JS 源解析（不吞错误，完整透传真实提示）
        if let site = appState?.config.sites.first(where: { $0.key == request.siteKey }),
           let route = currentRoute {
            if site.capability == .catPawOpen {
                isCloudOrCatPawStream = true
                statusBanner = "正在解析猫源画质与地址..."
                do {
                    let result = try await CatPawOpenRuntime.shared.resolvePlayURL(site: site, flag: route.name, id: episode.url)
                    self.qualityOptions = result.options
                    self.selectedQualityIndex = 0
                    targetURLString = result.options[0].url
                    for (k, v) in result.headers { headers[k] = v }
                    statusBanner = result.options.count > 1 ? "已优选：\(result.options[0].label)" : nil
                } catch {
                    statusBanner = nil
                    errorMessage = error.localizedDescription
                    isBuffering = false
                    return
                }
            } else if site.capability == .drpyJS && !episode.url.hasPrefix("http") {
                if let resolved = await DrpyJSEngine.shared.resolvePlayURL(site: site, flag: route.name, id: episode.url) {
                    targetURLString = resolved.url
                    for (k, v) in resolved.headers { headers[k] = v }
                }
            }
        }

        // 1. 网盘分享链接转存解析 4K 直链（不吞错误）
        if CloudDriveService.shared.isCloudShareURL(targetURLString) {
            isCloudOrCatPawStream = true
            statusBanner = "正在解析网盘 4K 原画直链..."
            do {
                let resolved = try await CloudDriveService.shared.resolveDirectStream(from: targetURLString)
                targetURLString = resolved.url.absoluteString
                for (k, v) in resolved.headers { headers[k] = v }
                statusBanner = nil
            } catch {
                statusBanner = nil
                errorMessage = "网盘直链解析失败：\(error.localizedDescription)。请前往「我的 → 网盘 4K 管理」或打开配置中心登录网盘账号。"
                isBuffering = false
                return
            }
        }

        if qualityOptions.isEmpty {
            qualityOptions = [QualityStreamOption(label: "默认", url: targetURLString)]
            selectedQualityIndex = 0
        }
        rawResolvedHeaders = headers

        applyStream(urlString: targetURLString, extraHeaders: headers, isCloudOrCatPaw: isCloudOrCatPawStream, seekTo: nil)

        // 恢复历史观看进度或跳过片头
        if !request.isLive {
            if let saved = appState?.historyPosition(siteKey: request.siteKey, vodId: request.vodId, episodeURL: episode.url),
               saved > 5 {
                self.pendingSeekTime = saved
            } else if settings.skipIntroSeconds > 0 {
                self.pendingSeekTime = Double(settings.skipIntroSeconds)
            }
        }
    }

    private func applyStream(urlString: String, extraHeaders: [String: String], isCloudOrCatPaw: Bool, seekTo: Double?) {
        let settings = appState?.settings ?? AppSettings()
        guard let rawURL = DualTrackNetwork.shared.normalizedURL(from: urlString) else {
            errorMessage = "无效的播放地址"
            isBuffering = false
            return
        }

        let lowerURL = rawURL.absoluteString.lowercased()
        let isMKV = lowerURL.contains(".mkv")
        let isLoopback = ["127.0.0.1", "localhost"].contains(rawURL.host?.lowercased() ?? "")
        let isM3U8 = lowerURL.contains(".m3u8")

        // 智能内核匹配：自动模式下检测到 MKV / 网盘原画 / 猫源代理流，优先选用 MPV
        if settings.playerPreference == .auto && triedKernels.isEmpty {
            if isMKV || isCloudOrCatPaw || isLoopback {
                activeKernel = .mpv
            }
        }
        triedKernels.insert(activeKernel)

        // 注入双轨 UA 与 Referer
        let mergedHeaders = DualTrackNetwork.shared.mediaHeaders(
            for: rawURL,
            siteUA: request.customUA,
            siteHeaders: extraHeaders
        )

        let needsCloudAuth = mergedHeaders["Cookie"] != nil || mergedHeaders["Authorization"] != nil

        // 严格规则：
        // - 猫源自带的 127.0.0.1 代理链接绝不套二次代理；
        // - MPV / VLC 原生支持 Header/Cookie，播大文件流时不套二次代理；
        // - 仅对非本地 M3U8 去广告，以及 AVPlayer 播需鉴权大文件时才走流式本地代理。
        let finalURL: URL
        if isM3U8 && settings.enableM3U8AdFilter && !request.isLive && !isLoopback {
            finalURL = LocalProxyServer.shared.registerProxyURL(
                for: rawURL,
                headers: mergedHeaders,
                filterM3U8Ads: true
            )
            statusBanner = "已启用 M3U8 去广告代理"
        } else if activeKernel == .avplayer && needsCloudAuth && !isLoopback {
            finalURL = LocalProxyServer.shared.registerProxyURL(
                for: rawURL,
                headers: mergedHeaders,
                filterM3U8Ads: false
            )
            statusBanner = "网盘 4K 流式代理已连接"
        } else {
            finalURL = rawURL
        }

        self.streamHeaders = mergedHeaders
        self.resolvedStreamURL = finalURL
        self.errorMessage = nil
        self.isBuffering = true
        if let seekTo, seekTo > 1 {
            self.pendingSeekTime = seekTo
        }

        startLoadTimeoutTimer()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self.statusBanner = nil
        }
    }

    /// 播放中手动切换清晰度并自动从当前进度续播
    func switchQuality(to index: Int) {
        guard index >= 0 && index < qualityOptions.count, index != selectedQualityIndex else { return }
        let resumeAt = currentTime
        selectedQualityIndex = index
        let option = qualityOptions[index]
        triedKernels = [activeKernel]
        statusBanner = "正在切换画质：\(option.label)"
        applyStream(urlString: option.url, extraHeaders: rawResolvedHeaders, isCloudOrCatPaw: true, seekTo: resumeAt)
    }

    func switchKernel(to kernel: ActivePlayerKernel) {
        guard kernel != activeKernel else { return }
        let resumeAt = currentTime
        activeKernel = kernel
        triedKernels.insert(kernel)
        appState?.settings.lastUsedKernel = kernel
        appState?.saveSettings()
        if selectedQualityIndex < qualityOptions.count {
            applyStream(
                urlString: qualityOptions[selectedQualityIndex].url,
                extraHeaders: rawResolvedHeaders,
                isCloudOrCatPaw: false,
                seekTo: resumeAt > 2 ? resumeAt : nil
            )
        } else if resumeAt > 2 {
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
        cancelLoadTimeout()
        let settings = appState?.settings ?? AppSettings()

        // 1. 优先尝试自动换线
        if settings.autoSwitchRoute && currentRouteIndex + 1 < request.routes.count {
            currentRouteIndex += 1
            let nextRoute = request.routes[currentRouteIndex]
            currentEpisodeIndex = min(currentEpisodeIndex, max(0, nextRoute.episodes.count - 1))
            statusBanner = "当前线路异常，已自动切换至 \(nextRoute.name)"
            startCurrentEpisode()
            return
        }

        // 2. 无更多线路可换时，自动尝试切换备用内核（MPV → VLC → AVPlayer）兜底
        let fallbackOrder: [ActivePlayerKernel] = [.mpv, .vlc, .avplayer]
        if let nextKernel = fallbackOrder.first(where: { !triedKernels.contains($0) }),
           selectedQualityIndex < qualityOptions.count {
            triedKernels.insert(nextKernel)
            activeKernel = nextKernel
            statusBanner = "当前内核解码失败，自动降级至 \(nextKernel.rawValue) 尝试播放"
            applyStream(
                urlString: qualityOptions[selectedQualityIndex].url,
                extraHeaders: rawResolvedHeaders,
                isCloudOrCatPaw: false,
                seekTo: currentTime > 2 ? currentTime : nil
            )
            return
        }

        errorMessage = reason
        isBuffering = false
    }

    func handlePlaybackFinished() {
        cancelLoadTimeout()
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

    // MARK: - 真实加载超时定时器

    private func startLoadTimeoutTimer() {
        cancelLoadTimeout()
        let timeoutSec = max(8, appState?.settings.loadTimeoutSeconds ?? 25)
        loadTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSec) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.isBuffering && self.currentTime < 0.5 && self.errorMessage == nil {
                self.handlePlaybackFailed("加载超时（\(timeoutSec) 秒无响应），请重试或切换线路/内核")
            }
        }
    }

    private func cancelLoadTimeout() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
    }
}
