import Foundation
import SwiftUI

enum PlayerKernelPreference: String, Codable, CaseIterable, Identifiable {
    case auto = "自动（记住上次选择）"
    case avplayer = "AVPlayer（系统省电）"
    case mpv = "MPV（4K/HDR/杜比/ASS）"

    var id: String { rawValue }
}

enum ActivePlayerKernel: String, Codable, CaseIterable, Identifiable {
    case avplayer = "AVPlayer"
    case mpv = "MPV"

    var id: String { rawValue }
}

enum PlayOrderMode: String, Codable, CaseIterable, Identifiable {
    case sequential = "顺序播放"
    case loopOne = "单集循环"
    case loopAll = "列表循环"

    var id: String { rawValue }
}

enum SubtitleColorPreset: String, Codable, CaseIterable, Identifiable {
    case white = "白色"
    case yellow = "明黄"
    case cyan = "冰蓝"
    case green = "护眼绿"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .white: return .white
        case .yellow: return Color(red: 1.0, green: 0.88, blue: 0.25)
        case .cyan: return Color(red: 0.45, green: 0.90, blue: 1.0)
        case .green: return Color(red: 0.55, green: 0.95, blue: 0.65)
        }
    }

    var mpvHex: String {
        switch self {
        case .white: return "#FFFFFFFF"
        case .yellow: return "#FFFFE040"
        case .cyan: return "#FF73E6FF"
        case .green: return "#FF8CF2A6"
        }
    }
}

/// 完整对标 AGENTS.md 与 iBox 风格的播放 / 双轨 UA / 字幕设置
struct AppSettings: Codable, Equatable {
    // MARK: 双轨 UA 策略（默认严格遵守 AGENTS.md）
    static let defaultConfigUA = "okhttp/3.12.13"
    static let defaultMediaUA = "Mozilla/5.0 (Linux; Android 12; HD1900 Build/SKQ1.211113.001; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/97.0.4692.98 Mobile Safari/537.36"
    static let defaultFTYConfigURL = "http://www.饭太硬.cc/tv"

    var configFetchUA: String = AppSettings.defaultConfigUA
    var defaultSiteUA: String = AppSettings.defaultMediaUA

    // MARK: 播放设置（对标 iBox）
    var autoSwitchRoute: Bool = true
    var autoNextEpisode: Bool = true
    var showBottomProgress: Bool = true
    var playOrderMode: PlayOrderMode = .sequential
    var shortDramaPortrait: Bool = true
    var backgroundPlayback: Bool = true
    var enableM3U8AdFilter: Bool = true

    var playerPreference: PlayerKernelPreference = .auto
    var lastUsedKernel: ActivePlayerKernel = .mpv
    var loadTimeoutSeconds: Int = 25
    var bufferTimeoutSeconds: Int = 25
    var skipIntroSeconds: Int = 0
    var skipOutroSeconds: Int = 0
    var defaultPlaybackRate: Double = 1.0

    // MARK: 字幕设置
    var subtitleFontSize: Double = 20
    var subtitleColor: SubtitleColorPreset = .white
    var subtitleOutlineEnabled: Bool = true

    // MARK: 自动更新
    var checkUpdatesOnLaunch: Bool = true
    var githubReleaseRepo: String = "wufan9111-creator/FoxTv-iOS"

    /// 根据偏好解析当前实际使用的播放器内核
    var resolvedKernel: ActivePlayerKernel {
        switch playerPreference {
        case .auto: return lastUsedKernel
        case .avplayer: return .avplayer
        case .mpv: return .mpv
        }
    }
}
