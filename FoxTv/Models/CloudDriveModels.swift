import Foundation

enum CloudDriveType: String, Codable, CaseIterable, Identifiable {
    case quark = "quark"
    case aliyun = "aliyun"
    case uc = "uc"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .aliyun: return "阿里云盘"
        case .uc: return "UC网盘"
        }
    }

    var badgeColorHex: String {
        switch self {
        case .quark: return "#3B82F6"
        case .aliyun: return "#8B5CF6"
        case .uc: return "#F97316"
        }
    }

    var defaultReferer: String {
        switch self {
        case .quark: return "https://pan.quark.cn/"
        case .aliyun: return "https://www.alipan.com/"
        case .uc: return "https://drive.uc.cn/"
        }
    }
}

struct CloudAccount: Identifiable, Codable, Equatable {
    var id: String { drive.rawValue }
    let drive: CloudDriveType
    var nickname: String
    var cookie: String
    var serviceTicket: String?
    var refreshToken: String?
    var accessToken: String?
    var updatedAt: Date

    var isLoggedIn: Bool {
        !cookie.isEmpty || !(refreshToken?.isEmpty ?? true) || !(accessToken?.isEmpty ?? true)
    }
}

struct CloudFileItem: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let drive: CloudDriveType
    let name: String
    let isFolder: Bool
    let sizeBytes: Int64
    let shareURL: String?
    let updatedAt: String?

    var formattedSize: String {
        if isFolder { return "文件夹" }
        let gb = Double(sizeBytes) / 1_073_741_824.0
        if gb >= 1.0 { return String(format: "%.2f GB", gb) }
        let mb = Double(sizeBytes) / 1_048_576.0
        if mb >= 1.0 { return String(format: "%.1f MB", mb) }
        return "\(max(1, sizeBytes / 1024)) KB"
    }

    var isVideo: Bool {
        let lower = name.lowercased()
        let exts = [".mp4", ".mkv", ".ts", ".m3u8", ".mov", ".avi", ".flv", ".webm", ".iso"]
        return exts.contains { lower.hasSuffix($0) }
    }
}

struct PanSearchItem: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let title: String
    let drive: CloudDriveType
    let shareURL: String
    let pwd: String?
    let sourceName: String
    let qualityTag: String
}
