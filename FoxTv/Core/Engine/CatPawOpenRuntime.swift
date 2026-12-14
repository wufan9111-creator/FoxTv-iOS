import Foundation
import CryptoKit
import Darwin

/// 清晰度档位选项（用于猫源多画质优选与播放页实时切换）
struct QualityStreamOption: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let url: String
}

enum CatPawError: LocalizedError {
    case runtimeUnavailable
    case md5Mismatch(expected: String, actual: String)
    case invalidBundle
    case nodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .runtimeUnavailable:
            return "当前构建未嵌入 NodeMobile.framework 或 NodeHost 脚本，请通过 GitHub Actions 重新打包"
        case .md5Mismatch(let expected, let actual):
            return "猫源脚本 MD5 校验失败（期望 \(expected.prefix(8))，实际 \(actual.prefix(8))）"
        case .invalidBundle:
            return "无效的 CatPawOpen 猫源包"
        case .nodeFailed(let msg):
            return "CatPawOpen 运行时错误：\(msg)"
        }
    }
}

/// CatPawOpen（猫源）iOS 原生运行时
/// 参考 jo32/tvbox-silicon (GPL-3.0) EmbeddedNodeHost 架构：
/// 1. 支持 `index.js.md5` / `index.js`（自动处理 HTTP Basic Auth、302 跳转伪装后缀、MD5 校验与本地缓存）；
/// 2. 通过 `dlopen("NodeMobile.framework/NodeMobile")` + `dlsym("node_start")` 启动内嵌 nodejs-mobile；
/// 3. 运行 `NodeHost/main.mjs` 本地服务，读取 `/config` 并调度 `/spider/<key>/<type>`（home/category/detail/search/play）；
/// 4. 自动把本机 Keychain 中已登录的夸克 / UC / 阿里云盘凭证通过 `drives` 注入猫源 `ENV`。
actor CatPawOpenRuntime {
    static let shared = CatPawOpenRuntime()

    static let isAvailable: Bool = {
        guard let frameworks = Bundle.main.privateFrameworksURL,
              Bundle.main.url(forResource: "main", withExtension: "mjs", subdirectory: "NodeHost") != nil else {
            return false
        }
        return FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("NodeMobile.framework/NodeMobile").path)
    }()

    private struct Control: Decodable {
        var port: Int?
        var token: String?
        var error: String?
    }

    private var controlTask: Task<Control, Error>?
    private var relistenTask: Task<Control, Error>?
    private var localBundlePathCache: [String: URL] = [:]
    private var lastKnownConfigCenterURL: URL?
    private var lastKnownBundlePort: Int?
    private var lastBundleInfo: (path: String, url: String)?

    private let loopbackSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 35
        cfg.httpMaximumConnectionsPerHost = 16
        cfg.connectionProxyDictionary = [:]
        return URLSession(configuration: cfg)
    }()

    // MARK: - 识别与解析 CatPawOpen 订阅

    static func isCatPawURL(_ urlString: String) -> Bool {
        let lower = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasSuffix(".js.md5") || lower.hasSuffix("/index.js") || lower.contains("index.js.md5")
    }

    /// 拉取并解析 CatPawOpen 订阅（含 Basic Auth、302 跳转、MD5 校验、Node 启动与 `/config` 站点提取）
    func fetchSubscription(from urlString: String) async throws -> TVBoxConfig {
        guard let originURL = DualTrackNetwork.shared.normalizedURL(from: urlString) else {
            throw URLError(.badURL)
        }

        let (bundleURL, expectedMD5) = try await resolveBundleURLAndMD5(originURL: originURL)
        let localFile = try await ensureLocalBundle(bundleURL: bundleURL, expectedMD5: expectedMD5)

        let configJSON = try await callNode(
            bundlePath: localFile.path,
            bundleURL: bundleURL.absoluteString,
            spiderPath: "",
            params: ["catConfig": "1"]
        )

        guard let video = configJSON["video"] as? [String: Any],
              let rawSites = video["sites"] as? [[String: Any]] else {
            throw CatPawError.invalidBundle
        }

        var sites: [TVBoxSite] = []
        for item in rawSites {
            guard let key = item["key"] as? String, !key.isEmpty,
                  let spiderPath = item["api"] as? String, spiderPath.hasPrefix("/spider/") else {
                continue
            }
            let name = (item["name"] as? String) ?? key
            let searchable = ((item["searchable"] as? NSNumber)?.intValue ?? 1) != 0
            let quickSearch = ((item["quickSearch"] as? NSNumber)?.intValue ?? 0) != 0
            let changeable = ((item["changeable"] as? NSNumber)?.intValue ?? 1) != 0
            let extStr = item["ext"] as? String

            sites.append(TVBoxSite(
                key: "cat_\(key)",
                name: name,
                type: 3,
                api: bundleURL.absoluteString,
                ext: extStr,
                extDict: ["localBundle": localFile.path],
                searchable: searchable,
                quickSearch: quickSearch,
                changeable: changeable,
                playerType: 2,
                timeout: 20,
                ua: nil,
                headers: nil,
                catPawOpenPath: spiderPath
            ))
        }

        guard !sites.isEmpty else {
            throw CatPawError.nodeFailed("猫源 /config 未返回任何可用站点")
        }

        return TVBoxConfig(sites: sites)
    }

    // MARK: - 站点调度（home / category / detail / search / play）

    func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        let json = try await invokeSpider(site: site, params: ["ac": "home"])
        if let rawData = try? JSONSerialization.data(withJSONObject: json),
           let rawText = String(data: rawData, encoding: .utf8),
           let foundURL = Self.extractConfigCenterURL(from: rawText) {
            lastKnownConfigCenterURL = foundURL
        }
        let cats: [VideoCategory] = (json["class"] as? [[String: Any]] ?? []).compactMap { item in
            let id = str(item["type_id"])
            let name = str(item["type_name"])
            guard !id.isEmpty, !name.isEmpty else { return nil }
            return VideoCategory(id: id, name: name)
        }
        let videos = parseVideos(json["list"] as? [[String: Any]] ?? [], site: site)
        return (cats, videos)
    }

    func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async throws -> [VideoItem] {
        let json = try await invokeSpider(site: site, params: [
            "ac": "category",
            "t": categoryId,
            "pg": "\(page)"
        ])
        return parseVideos(json["list"] as? [[String: Any]] ?? [], site: site)
    }

    func search(site: TVBoxSite, keyword: String) async throws -> [VideoItem] {
        let start = Date()
        let json = try await invokeSpider(site: site, params: [
            "ac": "search",
            "wd": keyword
        ])
        let latency = Int(Date().timeIntervalSince(start) * 1000)
        return parseVideos(json["list"] as? [[String: Any]] ?? [], site: site, latencyMs: latency)
    }

    func fetchDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        let json = try await invokeSpider(site: site, params: [
            "ac": "detail",
            "ids": vodId
        ])
        if let rawData = try? JSONSerialization.data(withJSONObject: json),
           let rawText = String(data: rawData, encoding: .utf8),
           let foundURL = Self.extractConfigCenterURL(from: rawText) {
            lastKnownConfigCenterURL = foundURL
        }
        guard let list = json["list"] as? [[String: Any]], let first = list.first else {
            let serverMsg = str(json["msg"]).isEmpty ? str(json["message"]) : str(json["msg"])
            let detailTip = serverMsg.isEmpty
                ? "未获取到详情数据（该网盘分享可能已失效，或尚未在配置中心登录对应网盘）"
                : serverMsg
            throw CatPawError.nodeFailed(detailTip)
        }

        let playFrom = str(first["vod_play_from"]).components(separatedBy: "$$$")
        let playURLs = str(first["vod_play_url"]).components(separatedBy: "$$$")
        var routes: [VideoPlayRoute] = []
        for idx in 0..<max(playFrom.count, playURLs.count) {
            let name = idx < playFrom.count && !playFrom[idx].isEmpty ? playFrom[idx] : "线路\(idx + 1)"
            let eps = CMSClient.parseEpisodes(idx < playURLs.count ? playURLs[idx] : "")
            if !eps.isEmpty {
                routes.append(VideoPlayRoute(name: name, episodes: eps))
            }
        }

        return VideoDetail(
            id: vodId,
            siteKey: site.key,
            siteName: site.name,
            title: str(first["vod_name"]),
            posterURL: str(first["vod_pic"]),
            remarks: str(first["vod_remarks"]),
            year: str(first["vod_year"]),
            area: str(first["vod_area"]),
            actor: str(first["vod_actor"]),
            director: str(first["vod_director"]),
            synopsis: str(first["vod_content"]),
            routes: routes
        )
    }

    func resolvePlayURL(site: TVBoxSite, flag: String, id: String) async throws -> (options: [QualityStreamOption], headers: [String: String]) {
        // NodeHost/main.mjs 通过 `'play' in params` 路由到 /play，并读取 params.play 作为 id
        let json = try await invokeSpider(site: site, params: [
            "play": id,
            "flag": flag
        ])

        var rawOptions: [QualityStreamOption] = []
        if let arr = json["url"] as? [Any], arr.count >= 2 {
            // 猫源多清晰度数组格式：["原画", url1, "4K", url2, "1080P", url3]
            var i = 0
            while i + 1 < arr.count {
                let label = str(arr[i]).trimmingCharacters(in: .whitespacesAndNewlines)
                let link = str(arr[i + 1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !link.isEmpty {
                    rawOptions.append(QualityStreamOption(label: label.isEmpty ? "线路\(i/2 + 1)" : label, url: link))
                }
                i += 2
            }
        } else if let u = json["url"] as? String, !u.isEmpty {
            rawOptions.append(QualityStreamOption(label: "默认", url: u))
        }

        guard !rawOptions.isEmpty else {
            let hint = str(json["msg"]).isEmpty ? str(json["message"]) : str(json["msg"])
            throw CatPawError.nodeFailed(hint.isEmpty ? "猫源未返回有效播放地址（可能需要先在配置中心登录网盘）" : hint)
        }

        // 按「原画 > 4K/2160P > 蓝光/1080P > 720P > 其他」自动优选最高画质
        let sorted = rawOptions.sorted { Self.qualityPriority($0.label) > Self.qualityPriority($1.label) }

        var headers: [String: String] = [:]
        if let h = json["header"] as? [String: Any] {
            for (k, v) in h { headers[k] = "\(v)" }
        } else if let hStr = json["header"] as? String,
                  let hData = hStr.data(using: .utf8),
                  let hObj = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
            for (k, v) in hObj { headers[k] = "\(v)" }
        }
        return (sorted, headers)
    }

    private static func qualityPriority(_ label: String) -> Int {
        let up = label.uppercased()
        if up.contains("原画") || up.contains("REMUX") || up.contains("ORIGIN") { return 100 }
        if up.contains("4K") || up.contains("2160") || up.contains("HDR") || up.contains("杜比") { return 90 }
        if up.contains("蓝光") || up.contains("1080") || up.contains("超清") { return 70 }
        if up.contains("720") || up.contains("高清") { return 50 }
        if up.contains("流畅") || up.contains("标清") { return 20 }
        return 40
    }

    /// 清除所有猫源本地持久化配置（Profiles 目录）
    func clearAllLocalProfiles() {
        let profilesDir = Self.storageRoot.appendingPathComponent("Profiles", isDirectory: true)
        try? FileManager.default.removeItem(at: profilesDir)
        lastKnownConfigCenterURL = nil
        lastKnownBundlePort = nil
    }

    // MARK: - CatPawOpen 本地配置中心地址解析

    /// 从文本或错误文案中提取本地配置中心地址（如 http://127.0.0.1:52380/website）
    static func extractConfigCenterURL(from text: String) -> URL? {
        let pattern = #"http://(?:127\.0\.0\.1|localhost|\d{1,3}(?:\.\d{1,3}){3}):\d+(?:/[A-Za-z0-9._~%/?#&=+:@!$*,;-]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else {
            return nil
        }
        var raw = String(text[range])
        // 排除媒体代理路径 /spider/.../proxy/...
        if raw.contains("/proxy/") { return nil }
        // 若返回局域网 IP，统一转为 127.0.0.1 以便本机内置 WebView 直接访问
        if let url = URL(string: raw),
           let host = url.host,
           host != "127.0.0.1" && host != "localhost",
           var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.host = "127.0.0.1"
            if let local = comps.url { return local }
        }
        if raw.hasSuffix(".") || raw.hasSuffix("。") {
            raw.removeLast()
        }
        return URL(string: raw)
    }

    /// 主动获取当前运行猫源的本地配置中心地址（优先通过 main.mjs catWebsite 获取实时端口，确保 100% 弹出配置网页）
    func resolveConfigCenterURL(for site: TVBoxSite?, hintText: String? = nil) async -> URL? {
        if let hint = hintText, let url = Self.extractConfigCenterURL(from: hint) {
            lastKnownConfigCenterURL = url
            return url
        }

        // 1. 优先直接向本地 Node 查询当前运行 bundle 的实时端口并拼接 /website（自动处理 iOS 挂起后的 rebind）
        var targetBundlePath: String?
        var targetBundleURL: String?

        if let site, site.capability == .catPawOpen {
            targetBundleURL = site.api
            if let cached = site.extDict?["localBundle"], FileManager.default.fileExists(atPath: cached) {
                targetBundlePath = cached
            } else if let bundleURL = DualTrackNetwork.shared.normalizedURL(from: site.api),
                      let file = try? await ensureLocalBundle(bundleURL: bundleURL, expectedMD5: nil) {
                targetBundlePath = file.path
            }
        } else if let last = lastBundleInfo {
            targetBundlePath = last.path
            targetBundleURL = last.url
        }

        if let bPath = targetBundlePath, let bURL = targetBundleURL,
           let res = try? await callNode(bundlePath: bPath, bundleURL: bURL, spiderPath: "", params: ["catWebsite": "1"]),
           let urlStr = res["url"] as? String,
           let url = URL(string: urlStr) {
            lastKnownConfigCenterURL = url
            return url
        }

        // 2. 兜底使用已缓存的本地端口直接拼接 /website
        if let port = lastKnownBundlePort, port > 0,
           let url = URL(string: "http://127.0.0.1:\(port)/website") {
            lastKnownConfigCenterURL = url
            return url
        }

        return lastKnownConfigCenterURL
    }

    // MARK: - 下载、MD5 校验与本地 Node 通信

    private func resolveBundleURLAndMD5(originURL: URL) async throws -> (URL, String?) {
        if originURL.path.lowercased().hasSuffix(".js.md5") {
            let (data, http) = try await DualTrackNetwork.shared.fetchData(url: originURL, track: .configFetch)
            guard (200..<300).contains(http.statusCode) else {
                throw CatPawError.nodeFailed("拉取 MD5 失败 (HTTP \(http.statusCode))")
            }
            let md5 = String(decoding: data.prefix(64), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard md5.count == 32 else {
                throw CatPawError.invalidBundle
            }
            let jsURL = originURL.deletingPathExtension()
            return (jsURL, md5)
        }
        return (originURL, nil)
    }

    private func ensureLocalBundle(bundleURL: URL, expectedMD5: String?) async throws -> URL {
        let cacheKey = "\(bundleURL.absoluteString)#\(expectedMD5 ?? "")"
        if let cached = localBundlePathCache[cacheKey], FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }

        let dir = Self.storageRoot.appendingPathComponent("Bundles", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let expectedMD5 {
            let target = dir.appendingPathComponent("\(expectedMD5).js")
            if FileManager.default.fileExists(atPath: target.path) {
                localBundlePathCache[cacheKey] = target
                return target
            }
        }

        // 支持 302 跳转伪装后缀与 HTTP Basic Auth（DualTrackNetwork 自动注入 Basic Auth）
        let (data, http) = try await DualTrackNetwork.shared.fetchData(url: bundleURL, track: .configFetch, timeout: 60)
        guard (200..<300).contains(http.statusCode), !data.isEmpty else {
            throw CatPawError.nodeFailed("下载猫源脚本失败 (HTTP \(http.statusCode))")
        }

        // 使用远端声明的 MD5 作为缓存版本键（部分猫源服务端 MD5 仅用于版本变更检测，不因字节差异拒绝加载）
        let fileKey = expectedMD5 ?? Self.md5Hex(data)
        let dest = dir.appendingPathComponent("\(fileKey).js")
        try data.write(to: dest, options: .atomic)
        localBundlePathCache[cacheKey] = dest
        return dest
    }

    private func invokeSpider(site: TVBoxSite, params: [String: String]) async throws -> [String: Any] {
        guard let spiderPath = site.catPawOpenPath, !spiderPath.isEmpty else {
            throw CatPawError.invalidBundle
        }
        let localPath: String
        if let cached = site.extDict?["localBundle"], FileManager.default.fileExists(atPath: cached) {
            localPath = cached
        } else if let bundleURL = DualTrackNetwork.shared.normalizedURL(from: site.api) {
            let file = try await ensureLocalBundle(bundleURL: bundleURL, expectedMD5: nil)
            localPath = file.path
        } else {
            throw CatPawError.invalidBundle
        }

        return try await callNode(
            bundlePath: localPath,
            bundleURL: site.api,
            spiderPath: spiderPath,
            params: params
        )
    }

    private func callNode(
        bundlePath: String,
        bundleURL: String,
        spiderPath: String,
        params: [String: String]
    ) async throws -> [String: Any] {
        guard Self.isAvailable else {
            throw CatPawError.runtimeUnavailable
        }

        var mergedParams = params
        if !spiderPath.isEmpty {
            mergedParams["catPawOpen"] = spiderPath
        }

        let profileKey = Self.md5Hex(Data(bundleURL.utf8))
        let profileDir = Self.storageRoot.appendingPathComponent("Profiles/\(profileKey)", isDirectory: true)
        try? FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)

        let payload: [String: Any] = [
            "operationId": UUID().uuidString,
            "bundle": bundlePath,
            "api": bundleURL,
            "profile": profileDir.path,
            "cloudAccounts": "",
            "proxy": NSNull(),
            "params": mergedParams,
            "drives": [String: String]()
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)

        let callTimeout: TimeInterval = (params["catConfig"] != nil) ? 35 : 20
        let control = try await startNode()
        let rawData: Data
        do {
            rawData = try await postCall(body: body, control: control, timeout: callTimeout)
        } catch let err as URLError where err.code == .cannotConnectToHost || err.code == .networkConnectionLost {
            let fresh = try await relisten(after: control)
            rawData = try await postCall(body: body, control: fresh, timeout: callTimeout)
        }

        guard let envelope = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw CatPawError.nodeFailed("无法解析 Node 返回数据")
        }
        // 缓存当前运行 bundle 的本地监听端口与路径，供配置中心直连使用
        if let port = (envelope["port"] as? NSNumber)?.intValue, port > 0 {
            lastKnownBundlePort = port
            lastBundleInfo = (path: bundlePath, url: bundleURL)
        }
        if let err = envelope["error"] as? String, !err.isEmpty {
            throw CatPawError.nodeFailed(err)
        }
        guard let resultStr = envelope["result"] as? String,
              let resultData = resultStr.data(using: .utf8),
              let resultObj = try JSONSerialization.jsonObject(with: resultData) as? [String: Any] else {
            throw CatPawError.nodeFailed("猫源返回为空")
        }
        return resultObj
    }

    private func postCall(body: Data, control: Control, timeout: TimeInterval = 20) async throws -> Data {
        guard let port = control.port, let token = control.token else {
            throw CatPawError.nodeFailed(control.error ?? "Node 服务未就绪")
        }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/call")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "x-yingxia-token")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body
        let (data, _) = try await loopbackSession.data(for: req)
        return data
    }

    private func startNode() async throws -> Control {
        if let existing = controlTask {
            return try await existing.value
        }
        let task = Task.detached { try await Self.launchEmbeddedNode() }
        controlTask = task
        return try await task.value
    }

    private func relisten(after stale: Control) async throws -> Control {
        if let current = try? await controlTask?.value, current.port != stale.port {
            return current
        }
        let task = relistenTask ?? Task.detached { try await Self.triggerRelisten(from: stale) }
        relistenTask = task
        defer { relistenTask = nil }
        let fresh = try await task.value
        controlTask = Task { fresh }
        return fresh
    }

    private static func launchEmbeddedNode() async throws -> Control {
        typealias NodeStart = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

        guard let main = Bundle.main.url(forResource: "main", withExtension: "mjs", subdirectory: "NodeHost"),
              let library = Bundle.main.privateFrameworksURL?.appendingPathComponent("NodeMobile.framework/NodeMobile"),
              let handle = dlopen(library.path, RTLD_NOW),
              let symbol = dlsym(handle, "node_start") else {
            throw CatPawError.runtimeUnavailable
        }

        let nodeStart = unsafeBitCast(symbol, to: NodeStart.self)
        let controlFile = storageRoot.appendingPathComponent("control.json")
        try? FileManager.default.removeItem(at: controlFile)
        FileManager.default.createFile(atPath: relistenFile.path, contents: nil)

        let arguments = ["node", main.path, controlFile.path, relistenFile.path]
        let thread = Thread {
            let strings = arguments.map { Array($0.utf8CString) }
            let total = strings.reduce(0) { $0 + $1.count }
            let block = UnsafeMutablePointer<CChar>.allocate(capacity: total)
            var argv: [UnsafeMutablePointer<CChar>?] = []
            var offset = 0
            for s in strings {
                (block + offset).initialize(from: s, count: s.count)
                argv.append(block + offset)
                offset += s.count
            }
            argv.append(nil)
            _ = argv.withUnsafeMutableBufferPointer { nodeStart(Int32(arguments.count), $0.baseAddress) }
        }
        thread.name = "foxtv-nodejs"
        thread.stackSize = 2 << 20
        thread.start()

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if let data = try? Data(contentsOf: controlFile),
               let ctrl = try? JSONDecoder().decode(Control.self, from: data) {
                return ctrl
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw CatPawError.nodeFailed("Node 运行时启动超时（30s）")
    }

    private static func triggerRelisten(from stale: Control) async throws -> Control {
        let controlFile = storageRoot.appendingPathComponent("control.json")
        if let handle = try? FileHandle(forWritingTo: relistenFile) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("\n".utf8))
            try? handle.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 80_000_000)
            if let data = try? Data(contentsOf: controlFile),
               let ctrl = try? JSONDecoder().decode(Control.self, from: data),
               ctrl.port != stale.port {
                return ctrl
            }
        }
        throw CatPawError.nodeFailed("Node 重建本地监听失败")
    }

    private func parseVideos(_ list: [[String: Any]], site: TVBoxSite, latencyMs: Int? = nil) -> [VideoItem] {
        list.compactMap { item in
            let id = str(item["vod_id"])
            let title = str(item["vod_name"])
            guard !id.isEmpty, !title.isEmpty else { return nil }
            let remarks = str(item["vod_remarks"])
            return VideoItem(
                id: id,
                siteKey: site.key,
                siteName: site.name,
                title: title,
                posterURL: str(item["vod_pic"]),
                remarks: remarks,
                latencyMs: latencyMs,
                resolutionTag: CMSClient.detectResolution(from: remarks)
            )
        }
    }

    private func str(_ val: Any?) -> String {
        if let s = val as? String { return s }
        if let n = val as? NSNumber { return n.stringValue }
        return ""
    }

    private static func md5Hex(_ data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let relistenFile = storageRoot.appendingPathComponent("relisten")

    static let storageRoot: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("com.foxtv.ios/CatPawOpen", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}
