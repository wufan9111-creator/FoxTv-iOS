import Foundation

/// 双轨 UA 网络客户端 + TVBox hosts 域名映射 + 站点级 Header/UA 覆盖
final class DualTrackNetwork: @unchecked Sendable {
    static let shared = DualTrackNetwork()

    enum Track {
        case configFetch
        case mediaOrSite
    }

    private let lock = NSLock()
    private var _configUA: String = AppSettings.defaultConfigUA
    private var _defaultSiteUA: String = AppSettings.defaultMediaUA
    private var _hostsMap: [String: String] = [:]
    private var _timeoutSeconds: TimeInterval = 25

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 8
        self.session = URLSession(configuration: config)
    }

    func update(settings: AppSettings, hosts: [String: String]? = nil) {
        lock.lock()
        _configUA = settings.configFetchUA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AppSettings.defaultConfigUA
            : settings.configFetchUA
        _defaultSiteUA = settings.defaultSiteUA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AppSettings.defaultMediaUA
            : settings.defaultSiteUA
        _timeoutSeconds = TimeInterval(max(5, settings.loadTimeoutSeconds))
        if let hosts {
            _hostsMap = hosts
        }
        lock.unlock()
    }

    func updateHosts(_ hosts: [String: String]) {
        lock.lock()
        _hostsMap = hosts
        lock.unlock()
    }

    var currentConfigUA: String {
        lock.lock(); defer { lock.unlock() }
        return _configUA
    }

    var currentDefaultSiteUA: String {
        lock.lock(); defer { lock.unlock() }
        return _defaultSiteUA
    }

    /// 将含中文字符（IDN）或未编码字符的 URL 字符串规范化为可用 URL
    func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = URL(string: trimmed), direct.host != nil {
            return direct
        }
        // 处理 IDN 中文域名（例如 http://www.饭太硬.cc/tv）
        var comps = URLComponents()
        if let range = trimmed.range(of: "://") {
            comps.scheme = String(trimmed[..<range.lowerBound])
            let rest = String(trimmed[range.upperBound...])
            let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            let authority = String(parts[0])
            let hostPort = authority.split(separator: ":", maxSplits: 1)
            comps.host = String(hostPort[0])
            if hostPort.count == 2, let port = Int(hostPort[1]) {
                comps.port = port
            }
            if parts.count == 2 {
                let pathAndQuery = "/" + String(parts[1])
                let pq = pathAndQuery.split(separator: "?", maxSplits: 1)
                comps.path = String(pq[0])
                if pq.count == 2 {
                    comps.query = String(pq[1])
                }
            }
            if let url = comps.url {
                return url
            }
        }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: encoded) {
            return url
        }
        return nil
    }

    /// 应用 TVBox hosts 映射并返回最终请求与目标 URL
    func buildRequest(
        url: URL,
        track: Track,
        siteUA: String? = nil,
        siteHeaders: [String: String]? = nil,
        extraHeaders: [String: String]? = nil,
        timeout: TimeInterval? = nil,
        applyHosts: Bool = true
    ) -> URLRequest {
        lock.lock()
        let configUA = _configUA
        let defaultSiteUA = _defaultSiteUA
        let hostsMap = _hostsMap
        let defaultTimeout = _timeoutSeconds
        lock.unlock()

        var targetURL = url
        var originalHost: String?

        if applyHosts, let host = url.host?.lowercased(), let mapped = hostsMap[host], !mapped.isEmpty {
            if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                originalHost = url.host
                comps.host = mapped
                if let rewritten = comps.url {
                    targetURL = rewritten
                }
            }
        }

        var request = URLRequest(url: targetURL, timeoutInterval: timeout ?? defaultTimeout)

        // 0. 自动解析 URL 中的 HTTP Basic Auth（如 http://wexfnw:wexfnw@host/...）
        if let user = targetURL.user {
            let password = targetURL.password ?? ""
            let credentials = "\(user):\(password)"
            if let encoded = credentials.data(using: .utf8)?.base64EncodedString() {
                request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
            }
        }

        // 1. 注入双轨默认 UA（若猫源/站点 Header 中已显式返回 User-Agent，绝不强行覆盖，防止 403）
        let hasCustomUA = (siteHeaders?.keys.contains { $0.caseInsensitiveCompare("User-Agent") == .orderedSame } == true) ||
                          (extraHeaders?.keys.contains { $0.caseInsensitiveCompare("User-Agent") == .orderedSame } == true)
        if !hasCustomUA {
            let resolvedUA: String
            switch track {
            case .configFetch:
                resolvedUA = (siteUA?.isEmpty == false ? siteUA! : configUA)
            case .mediaOrSite:
                resolvedUA = (siteUA?.isEmpty == false ? siteUA! : defaultSiteUA)
            }
            request.setValue(resolvedUA, forHTTPHeaderField: "User-Agent")
        }

        // 2. 自动补充 Referer（仅站点/媒体轨道；若猫源/站点已显式返回 Referer 则尊重原值）
        let hasCustomReferer = (siteHeaders?.keys.contains { $0.caseInsensitiveCompare("Referer") == .orderedSame } == true) ||
                               (extraHeaders?.keys.contains { $0.caseInsensitiveCompare("Referer") == .orderedSame } == true)
        if track == .mediaOrSite && !hasCustomReferer, let scheme = url.scheme, let host = url.host {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }

        // 3. hosts 映射保留原始 Host 头
        if let originalHost, targetURL.scheme == "http" {
            request.setValue(originalHost, forHTTPHeaderField: "Host")
        }

        // 4. 站点级 Header 覆盖（完整保留猫源 play 返回的 UA / Referer / Cookie）
        siteHeaders?.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }

        // 5. 请求级 Header 覆盖
        extraHeaders?.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }

        return request
    }

    /// 返回给播放器（AVPlayer / MPV / 代理）使用的请求头字典
    func mediaHeaders(for url: URL, siteUA: String? = nil, siteHeaders: [String: String]? = nil) -> [String: String] {
        let req = buildRequest(url: url, track: .mediaOrSite, siteUA: siteUA, siteHeaders: siteHeaders)
        return req.allHTTPHeaderFields ?? [:]
    }

    func fetchData(
        urlString: String,
        track: Track,
        siteUA: String? = nil,
        siteHeaders: [String: String]? = nil,
        extraHeaders: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = normalizedURL(from: urlString) else {
            throw URLError(.badURL)
        }
        return try await fetchData(
            url: url,
            track: track,
            siteUA: siteUA,
            siteHeaders: siteHeaders,
            extraHeaders: extraHeaders,
            timeout: timeout
        )
    }

    func fetchData(
        url: URL,
        track: Track,
        siteUA: String? = nil,
        siteHeaders: [String: String]? = nil,
        extraHeaders: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let request = buildRequest(
            url: url,
            track: track,
            siteUA: siteUA,
            siteHeaders: siteHeaders,
            extraHeaders: extraHeaders,
            timeout: timeout,
            applyHosts: true
        )
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        } catch {
            // 如果 hosts 映射导致 TLS 证书不匹配或连接失败，自动回退直连原域名重试一次
            if request.url?.host != url.host {
                let fallbackRequest = buildRequest(
                    url: url,
                    track: track,
                    siteUA: siteUA,
                    siteHeaders: siteHeaders,
                    extraHeaders: extraHeaders,
                    timeout: timeout,
                    applyHosts: false
                )
                let (data, response) = try await session.data(for: fallbackRequest)
                guard let http = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }
                return (data, http)
            }
            throw error
        }
    }

    func fetchText(
        urlString: String,
        track: Track,
        siteUA: String? = nil,
        siteHeaders: [String: String]? = nil,
        extraHeaders: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> String {
        let (data, _) = try await fetchData(
            urlString: urlString,
            track: track,
            siteUA: siteUA,
            siteHeaders: siteHeaders,
            extraHeaders: extraHeaders,
            timeout: timeout
        )
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }
}
