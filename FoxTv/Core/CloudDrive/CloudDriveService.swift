import Foundation
import Security

/// 网盘 4K 核心服务：本机 Keychain 凭证存储 + 夸克/UC/阿里云盘文件浏览与原画直链获取
final class CloudDriveService: @unchecked Sendable {
    static let shared = CloudDriveService()

    private let keychainService = "com.foxtv.ios.clouddrive"
    private let lock = NSLock()
    private var cachedAccounts: [CloudDriveType: CloudAccount] = [:]

    private init() {
        loadAllAccounts()
    }

    // MARK: - Keychain 凭证管理（Token 仅存本机）

    func allAccounts() -> [CloudAccount] {
        lock.lock(); defer { lock.unlock() }
        return CloudDriveType.allCases.compactMap { cachedAccounts[$0] }
    }

    func account(for drive: CloudDriveType) -> CloudAccount? {
        lock.lock(); defer { lock.unlock() }
        return cachedAccounts[drive]
    }

    func saveAccount(_ account: CloudAccount) {
        lock.lock()
        cachedAccounts[account.drive] = account
        lock.unlock()

        guard let data = try? JSONEncoder().encode(account) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account.drive.rawValue
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        SecItemAdd(item as CFDictionary, nil)
    }

    func removeAccount(for drive: CloudDriveType) {
        lock.lock()
        cachedAccounts.removeValue(forKey: drive)
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: drive.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func loadAllAccounts() {
        for drive in CloudDriveType.allCases {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: drive.rawValue,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var result: AnyObject?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let data = result as? Data,
               let acc = try? JSONDecoder().decode(CloudAccount.self, from: data) {
                cachedAccounts[drive] = acc
            }
        }
    }

    // MARK: - 识别与解析网盘分享链接

    func isCloudShareURL(_ urlString: String) -> Bool {
        let lower = urlString.lowercased()
        return lower.contains("pan.quark.cn/s/") ||
               lower.contains("drive.uc.cn/s/") ||
               lower.contains("alipan.com/s/") ||
               lower.contains("aliyundrive.com/s/")
    }

    /// 列出用户网盘目录（优先夸克、UC）
    func listFiles(drive: CloudDriveType, parentId: String = "0") async throws -> [CloudFileItem] {
        guard let account = account(for: drive), account.isLoggedIn else {
            throw URLError(.userAuthenticationRequired)
        }

        switch drive {
        case .quark, .uc:
            return try await listQuarkOrUCFiles(drive: drive, account: account, parentId: parentId)
        case .aliyun:
            return []
        }
    }

    private func listQuarkOrUCFiles(drive: CloudDriveType, account: CloudAccount, parentId: String) async throws -> [CloudFileItem] {
        let host = drive == .quark ? "https://drive-pc.quark.cn" : "https://pc-api.uc.cn"
        let pr = drive == .quark ? "ucpro" : "UCBrowser"
        let urlStr = "\(host)/1/clouddrive/file/sort?pr=\(pr)&fr=pc&pdir_fid=\(parentId)&_page=1&_size=100&_fetch_total=1&_sort=file_type:asc,updated_at:desc"
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(account.cookie, forHTTPHeaderField: "Cookie")
        req.setValue(drive.defaultReferer, forHTTPHeaderField: "Referer")
        req.setValue(DualTrackNetwork.shared.currentDefaultSiteUA, forHTTPHeaderField: "User-Agent")

        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let list = ((json?["data"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []

        return list.compactMap { item in
            guard let fid = item["fid"] as? String,
                  let name = item["file_name"] as? String else { return nil }
            let isDir = (item["dir"] as? Bool) ?? ((item["file_type"] as? Int) == 0)
            let size = (item["size"] as? NSNumber)?.int64Value ?? 0
            return CloudFileItem(
                id: fid,
                drive: drive,
                name: name,
                isFolder: isDir,
                sizeBytes: size,
                shareURL: nil,
                updatedAt: nil
            )
        }
    }

    /// 获取夸克 / UC 网盘文件 4K 原画下载直链（自动携带 Cookie / Referer 供本地代理使用）
    func fetchDirectDownloadURL(drive: CloudDriveType, fileId: String) async throws -> (url: URL, headers: [String: String]) {
        guard let account = account(for: drive), account.isLoggedIn else {
            throw URLError(.userAuthenticationRequired)
        }

        let host = drive == .quark ? "https://drive-pc.quark.cn" : "https://pc-api.uc.cn"
        let pr = drive == .quark ? "ucpro" : "UCBrowser"
        guard let url = URL(string: "\(host)/1/clouddrive/file/download?pr=\(pr)&fr=pc") else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(account.cookie, forHTTPHeaderField: "Cookie")
        req.setValue(drive.defaultReferer, forHTTPHeaderField: "Referer")
        req.setValue(DualTrackNetwork.shared.currentDefaultSiteUA, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fids": [fileId]])

        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let list = json?["data"] as? [[String: Any]],
              let first = list.first,
              let downloadURLStr = first["download_url"] as? String,
              let downloadURL = URL(string: downloadURLStr) else {
            throw URLError(.cannotParseResponse)
        }

        let headers: [String: String] = [
            "Cookie": account.cookie,
            "Referer": drive.defaultReferer,
            "User-Agent": DualTrackNetwork.shared.currentDefaultSiteUA
        ]
        return (downloadURL, headers)
    }

    /// 从分享链接自动转存并解析 4K 直链
    func resolveDirectStream(from shareURL: String) async throws -> (url: URL, headers: [String: String]) {
        // 如果已经是直链，直接返回
        if let u = URL(string: shareURL), !isCloudShareURL(shareURL) {
            return (u, [:])
        }
        // 识别夸克分享链接 pwd_id
        if shareURL.contains("pan.quark.cn/s/"),
           let account = account(for: .quark), account.isLoggedIn {
            let pwdId = shareURL.components(separatedBy: "/s/").last?
                .components(separatedBy: "?").first?
                .components(separatedBy: "#").first ?? ""
            if !pwdId.isEmpty {
                return try await resolveQuarkShare(pwdId: pwdId, account: account)
            }
        }
        throw URLError(.userAuthenticationRequired)
    }

    private func resolveQuarkShare(pwdId: String, account: CloudAccount) async throws -> (url: URL, headers: [String: String]) {
        // 1. 获取 stoken
        guard let tokenURL = URL(string: "https://drive-pc.quark.cn/1/clouddrive/share/sharepage/token?pr=ucpro&fr=pc") else {
            throw URLError(.badURL)
        }
        var tokenReq = URLRequest(url: tokenURL, timeoutInterval: 15)
        tokenReq.httpMethod = "POST"
        tokenReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        tokenReq.setValue(account.cookie, forHTTPHeaderField: "Cookie")
        tokenReq.setValue(CloudDriveType.quark.defaultReferer, forHTTPHeaderField: "Referer")
        tokenReq.setValue(DualTrackNetwork.shared.currentDefaultSiteUA, forHTTPHeaderField: "User-Agent")
        tokenReq.httpBody = try JSONSerialization.data(withJSONObject: ["pwd_id": pwdId, "passcode": ""])

        let (tokenData, _) = try await URLSession.shared.data(for: tokenReq)
        let tokenJson = try JSONSerialization.jsonObject(with: tokenData) as? [String: Any]
        guard let stoken = (tokenJson?["data"] as? [String: Any])?["stoken"] as? String else {
            throw URLError(.cannotParseResponse)
        }

        // 2. 获取分享内视频列表
        let encodedToken = stoken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? stoken
        guard let detailURL = URL(string: "https://drive-pc.quark.cn/1/clouddrive/share/sharepage/detail?pr=ucpro&fr=pc&pwd_id=\(pwdId)&stoken=\(encodedToken)&pdir_fid=0&_page=1&_size=50") else {
            throw URLError(.badURL)
        }
        var detailReq = URLRequest(url: detailURL, timeoutInterval: 15)
        detailReq.setValue(account.cookie, forHTTPHeaderField: "Cookie")
        detailReq.setValue(CloudDriveType.quark.defaultReferer, forHTTPHeaderField: "Referer")
        detailReq.setValue(DualTrackNetwork.shared.currentDefaultSiteUA, forHTTPHeaderField: "User-Agent")

        let (detailData, _) = try await URLSession.shared.data(for: detailReq)
        let detailJson = try JSONSerialization.jsonObject(with: detailData) as? [String: Any]
        let list = ((detailJson?["data"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
        guard let videoItem = list.first(where: { ($0["dir"] as? Bool) != true }),
              let fid = videoItem["fid"] as? String else {
            throw URLError(.fileDoesNotExist)
        }

        return try await fetchDirectDownloadURL(drive: .quark, fileId: fid)
    }
}
