import Foundation

struct AppReleaseInfo: Equatable {
    let version: String
    let notes: String
    let downloadURL: URL?
}

/// App 启动新版本检查器（读取 GitHub Releases，无商业 SDK、无追踪）
enum UpdateChecker {
    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static func checkLatestRelease(githubRepo: String) async -> AppReleaseInfo? {
        let trimmed = githubRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("/"),
              let url = URL(string: "https://api.github.com/repos/\(trimmed)/releases/latest") else {
            return nil
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("FoxTv-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            return nil
        }

        let remoteVersion = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard remoteVersion.compare(currentVersion, options: .numeric) == .orderedDescending else {
            return nil
        }

        let notes = (json["body"] as? String) ?? "发现新版本 \(remoteVersion)"
        let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:))
        return AppReleaseInfo(version: remoteVersion, notes: notes, downloadURL: htmlURL)
    }
}
