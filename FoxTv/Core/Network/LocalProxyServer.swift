import Foundation
import Network
import AVFoundation

/// 本地 HTTP 代理服务（基于 Apple 原生 Network.framework）
/// 职责：
/// 1. `/m3u8`：拦截 M3U8 列表，执行智能去广告过滤（M3U8AdFilter）并返回干净分片；
/// 2. `/stream`：为夸克/阿里/UC 网盘 4K 直链注入 Cookie / Referer / UA 并完整透传 HTTP Range；
/// 3. 配置后台音频会话保活，避免切后台或投屏时代理被系统挂起断流。
final class LocalProxyServer: @unchecked Sendable {
    static let shared = LocalProxyServer()

    private let queue = DispatchQueue(label: "com.foxtv.localproxy", qos: .userInitiated)
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private var isRunning = false

    private let lock = NSLock()
    private var proxyTokens: [String: ProxyTarget] = [:]

    struct ProxyTarget {
        let url: URL
        let headers: [String: String]
        let filterM3U8Ads: Bool
    }

    private init() {}

    func startIfNeeded() {
        configureBackgroundAudioSession()
        guard !isRunning else { return }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: .any)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let assigned = listener.port?.rawValue {
                        self.port = assigned
                        self.isRunning = true
                        print("[LocalProxyServer] Listening on http://127.0.0.1:\(assigned)")
                    }
                case .failed, .cancelled:
                    self.isRunning = false
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            print("[LocalProxyServer] Failed to start: \(error)")
        }
    }

    /// 配置音频会话支持后台播放与 AirPlay/投屏保活
    func configureBackgroundAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            print("[LocalProxyServer] AudioSession error: \(error)")
        }
    }

    /// 为指定播放地址生成本地代理 URL（支持 M3U8 去广告或网盘鉴权透传）
    func registerProxyURL(for targetURL: URL, headers: [String: String], filterM3U8Ads: Bool) -> URL {
        startIfNeeded()
        guard port > 0 else { return targetURL }

        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        lock.lock()
        // 清理过旧 token，防止内存增长
        if proxyTokens.count > 64 {
            proxyTokens.removeAll()
        }
        proxyTokens[token] = ProxyTarget(url: targetURL, headers: headers, filterM3U8Ads: filterM3U8Ads)
        lock.unlock()

        let ext = filterM3U8Ads ? ".m3u8" : ""
        return URL(string: "http://127.0.0.1:\(port)/proxy/\(token)\(ext)") ?? targetURL
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, error == nil,
                  let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let lines = requestText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                connection.cancel()
                return
            }

            let parts = requestLine.components(separatedBy: " ")
            guard parts.count >= 2 else {
                connection.cancel()
                return
            }

            let method = parts[0].uppercased()
            let path = parts[1]

            var incomingRange: String?
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("range:") {
                    incomingRange = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                }
            }

            // 解析 /proxy/<token>[.m3u8]
            guard path.hasPrefix("/proxy/") else {
                self.sendError(connection: connection, status: "404 Not Found")
                return
            }

            let rawToken = String(path.dropFirst("/proxy/".count))
                .components(separatedBy: "?").first ?? ""
            let token = rawToken.replacingOccurrences(of: ".m3u8", with: "")

            self.lock.lock()
            let target = self.proxyTokens[token]
            self.lock.unlock()

            guard let target else {
                self.sendError(connection: connection, status: "404 Not Found")
                return
            }

            Task {
                await self.forward(target: target, method: method, rangeHeader: incomingRange, connection: connection)
            }
        }
    }

    private func forward(target: ProxyTarget, method: String, rangeHeader: String?, connection: NWConnection) async {
        var req = URLRequest(url: target.url, timeoutInterval: 25)
        req.httpMethod = method
        for (k, v) in target.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let rangeHeader, !target.filterM3U8Ads {
            req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                sendError(connection: connection, status: "502 Bad Gateway")
                return
            }

            var payload = data
            var contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"

            if target.filterM3U8Ads,
               let text = String(data: data, encoding: .utf8),
               text.contains("#EXTM3U") {
                let filtered = M3U8AdFilter.filter(text, baseURL: http.url ?? target.url)
                payload = Data(filtered.utf8)
                contentType = "application/vnd.apple.mpegurl; charset=utf-8"
            }

            var headerLines: [String] = [
                "HTTP/1.1 \(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode))",
                "Content-Type: \(contentType)",
                "Content-Length: \(payload.count)",
                "Accept-Ranges: bytes",
                "Access-Control-Allow-Origin: *",
                "Connection: close"
            ]
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range"), !target.filterM3U8Ads {
                headerLines.append("Content-Range: \(contentRange)")
            }

            let headerData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            var full = headerData
            if method != "HEAD" {
                full.append(payload)
            }

            connection.send(content: full, completion: .contentProcessed { _ in
                connection.cancel()
            })
        } catch {
            sendError(connection: connection, status: "502 Bad Gateway")
        }
    }

    private func sendError(connection: NWConnection, status: String) {
        let resp = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
