import Foundation
import JavaScriptCore

/// 基于 iOS 系统 JavaScriptCore 的 drpy2 JS 源运行时
/// 支持饭太硬配置中的虎牙/斗鱼/儿童启蒙及社区 drpy2 JS 规则源，热更新无需重装 App
actor DrpyJSEngine {
    static let shared = DrpyJSEngine()

    private var scriptCache: [String: String] = [:]

    func clearCache() {
        scriptCache.removeAll()
    }

    private func loadScript(urlString: String) async throws -> String {
        if let cached = scriptCache[urlString] {
            return cached
        }
        let text = try await DualTrackNetwork.shared.fetchText(urlString: urlString, track: .mediaOrSite)
        scriptCache[urlString] = text
        return text
    }

    /// 创建并初始化一个带有同步 HTTP 桥接（req）的 JSContext
    private func makeContext(site: TVBoxSite) async throws -> JSContext {
        guard let ctx = JSContext() else {
            throw URLError(.cannotCreateFile)
        }

        ctx.exceptionHandler = { _, exception in
            if let msg = exception?.toString() {
                print("[DrpyJSEngine] JS Exception: \(msg)")
            }
        }

        // 注入同步网络请求桥接 `req(url, options)`，走双轨 UA 策略
        let reqBlock: @convention(block) (String, JSValue?) -> [String: Any] = { urlString, options in
            var method = "GET"
            var headers: [String: String] = [:]
            var bodyData: Data?

            if let dict = options?.toDictionary() as? [String: Any] {
                if let m = dict["method"] as? String { method = m.uppercased() }
                if let h = dict["headers"] as? [String: Any] {
                    for (k, v) in h { headers[k] = "\(v)" }
                }
                if let body = dict["body"] as? String {
                    bodyData = body.data(using: .utf8)
                } else if let dataStr = dict["data"] as? String {
                    bodyData = dataStr.data(using: .utf8)
                }
            }

            guard let url = DualTrackNetwork.shared.normalizedURL(from: urlString) else {
                return ["content": "", "headers": [:], "code": 0]
            }

            var request = DualTrackNetwork.shared.buildRequest(
                url: url,
                track: .mediaOrSite,
                siteUA: site.ua,
                siteHeaders: site.headers,
                extraHeaders: headers,
                timeout: TimeInterval(site.timeout ?? 15)
            )
            request.httpMethod = method
            request.httpBody = bodyData

            let semaphore = DispatchSemaphore(value: 0)
            var resultContent = ""
            var resultHeaders: [String: String] = [:]
            var statusCode = 0

            let task = URLSession.shared.dataTask(with: request) { data, response, _ in
                if let http = response as? HTTPURLResponse {
                    statusCode = http.statusCode
                    for (k, v) in http.allHeaderFields {
                        resultHeaders["\(k)"] = "\(v)"
                    }
                }
                if let data {
                    resultContent = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                }
                semaphore.signal()
            }
            task.resume()
            _ = semaphore.wait(timeout: .now() + .seconds(site.timeout ?? 15))

            return [
                "content": resultContent,
                "headers": resultHeaders,
                "code": statusCode
            ]
        }

        ctx.setObject(reqBlock, forKeyedSubscript: "req" as NSString)

        // 注入基础 console / local / joinUrl 垫片
        let shim = """
        var console = { log: function(){}, warn: function(){}, error: function(){} };
        var local = {
            _store: {},
            get: function(k, key) { return this._store[k + ':' + key] || ''; },
            set: function(k, key, v) { this._store[k + ':' + key] = String(v); },
            delete: function(k, key) { delete this._store[k + ':' + key]; }
        };
        """
        ctx.evaluateScript(shim)

        // 加载主 JS 运行时（如 drpy2.min.js）与规则脚本（ext）
        if site.api.hasPrefix("http") {
            let coreJS = try await loadScript(urlString: site.api)
            ctx.evaluateScript(coreJS)
        }
        if let ext = site.ext, ext.hasPrefix("http") {
            let ruleJS = try await loadScript(urlString: ext)
            ctx.evaluateScript("var __foxtv_rule = " + (ruleJS.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("var rule") ? "null;\n" + ruleJS : ruleJS))
        }

        // 若存在标准 __jsEvalReturn 或 init 函数则初始化
        if let ext = site.ext {
            let escaped = ext.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            ctx.evaluateScript("if (typeof init === 'function') { try { init(\"\(escaped)\"); } catch(e) {} }")
        }

        return ctx
    }

    func fetchHome(site: TVBoxSite) async throws -> ([VideoCategory], [VideoItem]) {
        let ctx = try await makeContext(site: site)
        let raw = ctx.evaluateScript("typeof home === 'function' ? home(false) : ''")?.toString() ?? ""
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], [])
        }
        let cats: [VideoCategory] = (json["class"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["type_id"] as? String, let name = item["type_name"] as? String else { return nil }
            return VideoCategory(id: id, name: name)
        }
        let vids = parseList(json["list"] as? [[String: Any]] ?? [], site: site)
        return (cats, vids)
    }

    func fetchCategory(site: TVBoxSite, categoryId: String, page: Int) async throws -> [VideoItem] {
        let ctx = try await makeContext(site: site)
        let raw = ctx.evaluateScript("typeof category === 'function' ? category('\(categoryId)', '\(page)', false, {}) : ''")?.toString() ?? ""
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return parseList(json["list"] as? [[String: Any]] ?? [], site: site)
    }

    func search(site: TVBoxSite, keyword: String) async throws -> [VideoItem] {
        let start = Date()
        let ctx = try await makeContext(site: site)
        let escaped = keyword.replacingOccurrences(of: "'", with: "\\'")
        let raw = ctx.evaluateScript("typeof search === 'function' ? search('\(escaped)', false) : ''")?.toString() ?? ""
        let latency = Int(Date().timeIntervalSince(start) * 1000)
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return parseList(json["list"] as? [[String: Any]] ?? [], site: site, latencyMs: latency)
    }

    func fetchDetail(site: TVBoxSite, vodId: String) async throws -> VideoDetail {
        let ctx = try await makeContext(site: site)
        let escaped = vodId.replacingOccurrences(of: "'", with: "\\'")
        let raw = ctx.evaluateScript("typeof detail === 'function' ? detail('\(escaped)') : ''")?.toString() ?? ""
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["list"] as? [[String: Any]],
              let first = list.first else {
            throw URLError(.cannotParseResponse)
        }

        let playFrom = (first["vod_play_from"] as? String ?? "默认").components(separatedBy: "$$$")
        let playURLs = (first["vod_play_url"] as? String ?? "").components(separatedBy: "$$$")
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
            title: first["vod_name"] as? String ?? "",
            posterURL: first["vod_pic"] as? String ?? "",
            remarks: first["vod_remarks"] as? String ?? "",
            year: first["vod_year"] as? String ?? "",
            area: first["vod_area"] as? String ?? "",
            actor: first["vod_actor"] as? String ?? "",
            director: first["vod_director"] as? String ?? "",
            synopsis: first["vod_content"] as? String ?? "",
            routes: routes
        )
    }

    func resolvePlayURL(site: TVBoxSite, flag: String, id: String) async -> (url: String, headers: [String: String])? {
        guard let ctx = try? await makeContext(site: site) else { return nil }
        let ef = flag.replacingOccurrences(of: "'", with: "\\'")
        let eid = id.replacingOccurrences(of: "'", with: "\\'")
        let raw = ctx.evaluateScript("typeof play === 'function' ? play('\(ef)', '\(eid)', []) : ''")?.toString() ?? ""
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = json["url"] as? String, !url.isEmpty else {
            return nil
        }
        var headers: [String: String] = [:]
        if let h = json["header"] as? [String: Any] {
            for (k, v) in h { headers[k] = "\(v)" }
        }
        return (url, headers)
    }

    private func parseList(_ list: [[String: Any]], site: TVBoxSite, latencyMs: Int? = nil) -> [VideoItem] {
        list.compactMap { item in
            let id = "\(item["vod_id"] ?? "")"
            let title = "\(item["vod_name"] ?? "")"
            guard !id.isEmpty, !title.isEmpty else { return nil }
            let remarks = "\(item["vod_remarks"] ?? "")"
            return VideoItem(
                id: id,
                siteKey: site.key,
                siteName: site.name,
                title: title,
                posterURL: "\(item["vod_pic"] ?? "")",
                remarks: remarks,
                latencyMs: latencyMs,
                resolutionTag: CMSClient.detectResolution(from: remarks)
            )
        }
    }
}
