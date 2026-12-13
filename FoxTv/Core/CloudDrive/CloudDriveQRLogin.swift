import Foundation

/// 网盘扫码登录引擎（参考 jo32/tvbox-silicon GPL-3.0 协议实现）
/// 支持夸克网盘、UC 网盘、阿里云盘手机 App 扫码授权，所有凭证仅保存在本机 Keychain。
struct CloudDriveQRLogin: Sendable {
    struct Credentials: Sendable, Equatable {
        let cookie: String
        let serviceTicket: String?
        let refreshToken: String?
        let accessToken: String?
    }

    enum Status: Sendable, Equatable {
        case waiting
        case expired
        case signedIn(Credentials)
    }

    let drive: CloudDriveType
    let qrContent: String
    private let token: String
    private let state: [String: String]

    private static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    static func start(_ drive: CloudDriveType) async throws -> CloudDriveQRLogin {
        switch drive {
        case .aliyun:
            return try await startAliyun()
        case .quark, .uc:
            let (_, members) = try await callQuarkOrUC(drive, action: "getTokenForQrcodeLogin", query: [:])
            guard let token = members?["token"] as? String, !token.isEmpty else {
                throw URLError(.cannotParseResponse)
            }
            return CloudDriveQRLogin(drive: drive, qrContent: qrPageURL(for: drive, token: token), token: token, state: [:])
        }
    }

    func poll() async throws -> Status {
        switch drive {
        case .aliyun:
            return try await pollAliyun()
        case .quark, .uc:
            let (status, members) = try await Self.callQuarkOrUC(drive, action: "getServiceTicketByQrcodeToken", query: ["token": token])
            switch status {
            case 2_000_000:
                guard let ticket = members?["service_ticket"] as? String else { return .expired }
                let creds = try await Self.completeQuarkOrUC(drive, ticket: ticket)
                return .signedIn(creds)
            case 50_004_001:
                return .waiting
            default:
                return .expired
            }
        }
    }

    // MARK: - Quark & UC

    private static func authHost(_ drive: CloudDriveType) -> String {
        drive == .quark ? "https://uop.quark.cn" : "https://api.open.uc.cn"
    }

    private static func clientID(_ drive: CloudDriveType) -> String {
        drive == .quark ? "532" : "381"
    }

    private static func domain(_ drive: CloudDriveType) -> String {
        drive == .quark ? "quark.cn" : "uc.cn"
    }

    private static func accountPage(_ drive: CloudDriveType) -> String {
        drive == .quark ? "https://pan.quark.cn/account/info" : "https://drive.uc.cn/account/info"
    }

    private static func qrPageURL(for drive: CloudDriveType, token: String) -> String {
        if drive == .quark {
            return "https://su.quark.cn/4_eMHBJ?token=\(token)&client_id=532&ssb=weblogin&uc_param_str=&uc_biz_str=S%3Acustom%7COPT%3ASAREA%400%7COPT%3AIMMERSIVE%401%7COPT%3ABACK_BTN_STYLE%400"
        } else {
            return "https://su.uc.cn/1_n0ZCv?token=\(token)&client_id=381&uc_param_str=&uc_biz_str=S%3Acustom%7CC%3Atitlebar_fix"
        }
    }

    private static func makeRequest(_ url: URL, drive: CloudDriveType) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue(drive.defaultReferer, forHTTPHeaderField: "Referer")
        return req
    }

    private static func callQuarkOrUC(_ drive: CloudDriveType, action: String, query: [String: String]) async throws -> (Int, [String: Any]?) {
        var comps = URLComponents(string: "\(authHost(drive))/cas/ajax/\(action)")!
        var items: [String: String] = [
            "client_id": clientID(drive),
            "v": "1.2",
            "request_id": UUID().uuidString.lowercased()
        ]
        for (k, v) in query { items[k] = v }
        comps.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, _) = try await URLSession.shared.data(for: makeRequest(comps.url!, drive: drive))
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let status = (obj?["status"] as? NSNumber)?.intValue ?? 0
        let members = (obj?["data"] as? [String: Any])?["members"] as? [String: Any]
        return (status, members)
    }

    private static func completeQuarkOrUC(_ drive: CloudDriveType, ticket: String) async throws -> Credentials {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var comps = URLComponents(string: accountPage(drive))!
        comps.queryItems = [URLQueryItem(name: "st", value: ticket), URLQueryItem(name: "lw", value: "scan")]
        let (_, _) = try await session.data(for: makeRequest(comps.url!, drive: drive))

        var fields: [String: String] = [:]
        let targetDomain = domain(drive)
        for cookie in session.configuration.httpCookieStorage?.cookies ?? [] {
            let d = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            if d == targetDomain || d.hasSuffix("." + targetDomain) {
                fields[cookie.name] = cookie.value
            }
        }

        let cookieHeader = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        guard !cookieHeader.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        return Credentials(cookie: cookieHeader, serviceTicket: ticket, refreshToken: nil, accessToken: nil)
    }

    // MARK: - Aliyun Drive

    private static let aliyunBaseQuery: [(String, String)] = [
        ("appName", "aliyun_drive"),
        ("fromSite", "52"),
        ("_bx-v", "2.2.3")
    ]

    private static func startAliyun() async throws -> CloudDriveQRLogin {
        var comps = URLComponents(string: "https://passport.aliyundrive.com/newlogin/qrcode/generate.do")!
        comps.queryItems = (aliyunBaseQuery + [
            ("appEntrance", "web"),
            ("isMobile", "false"),
            ("lang", "zh_CN"),
            ("returnUrl", ""),
            ("bizParams", "")
        ]).map { URLQueryItem(name: $0.0, value: $0.1) }

        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://passport.aliyundrive.com/", forHTTPHeaderField: "Referer")

        let (data, _) = try await URLSession.shared.data(for: req)
        let content = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["content"] as? [String: Any])?["data"] as? [String: Any]
        guard let code = content?["codeContent"] as? String,
              let ck = content?["ck"] as? String,
              let t = content?["t"] else {
            throw URLError(.cannotParseResponse)
        }
        return CloudDriveQRLogin(drive: .aliyun, qrContent: code, token: ck, state: ["t": "\(t)"])
    }

    private func pollAliyun() async throws -> Status {
        var comps = URLComponents(string: "https://passport.aliyundrive.com/newlogin/qrcode/query.do")!
        comps.queryItems = Self.aliyunBaseQuery.map { URLQueryItem(name: $0.0, value: $0.1) }

        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://passport.aliyundrive.com/", forHTTPHeaderField: "Referer")

        var form = URLComponents()
        form.queryItems = [
            ("t", state["t"] ?? ""),
            ("ck", token),
            ("appName", "aliyun_drive"),
            ("appEntrance", "web"),
            ("isMobile", "false"),
            ("lang", "zh_CN"),
            ("returnUrl", ""),
            ("fromSite", "52"),
            ("bizParams", "")
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        req.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        let content = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["content"] as? [String: Any])?["data"] as? [String: Any]
        switch content?["qrCodeStatus"] as? String {
        case "NEW", "SCANED":
            return .waiting
        case "CONFIRMED":
            if let bizExt = content?["bizExt"] as? String,
               let refresh = Self.extractAliyunRefreshToken(bizExt) {
                return .signedIn(Credentials(cookie: "", serviceTicket: nil, refreshToken: refresh, accessToken: nil))
            }
            return .expired
        default:
            return .expired
        }
    }

    private static func extractAliyunRefreshToken(_ bizExt: String) -> String? {
        guard let data = Data(base64Encoded: bizExt) else { return nil }
        let ascii = String(decoding: data.map { $0 < 0x80 ? $0 : 0x20 }, as: UTF8.self)
        guard let range = ascii.range(of: #""refreshToken"\s*:\s*"([0-9A-Za-z]+)""#, options: .regularExpression) else {
            return nil
        }
        let segment = String(ascii[range])
        return segment.components(separatedBy: "\"").dropLast().last
    }
}
