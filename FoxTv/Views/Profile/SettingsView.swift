import SwiftUI

/// 完整对标 iBox 与 AGENTS.md 的播放、双轨 UA 与字幕设置页
struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var cacheCleared = false

    var body: some View {
        Form {
            Section("播放器与画质") {
                Picker("默认播放器", selection: $appState.settings.playerPreference) {
                    ForEach(PlayerKernelPreference.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Toggle("自动换线", isOn: $appState.settings.autoSwitchRoute)
                Toggle("自动播放下一集", isOn: $appState.settings.autoNextEpisode)
                Toggle("底部微进度条", isOn: $appState.settings.showBottomProgress)
                Picker("播放顺序", selection: $appState.settings.playOrderMode) {
                    ForEach(PlayOrderMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Toggle("短剧竖屏播放", isOn: $appState.settings.shortDramaPortrait)
                Toggle("后台播放与代理保活", isOn: $appState.settings.backgroundPlayback)
                Toggle("M3U8 智能去广告", isOn: $appState.settings.enableM3U8AdFilter)
            }

            Section("超时与跳过片头") {
                Stepper("加载超时：\(appState.settings.loadTimeoutSeconds) 秒", value: $appState.settings.loadTimeoutSeconds, in: 10...60, step: 5)
                Stepper("缓冲超时：\(appState.settings.bufferTimeoutSeconds) 秒", value: $appState.settings.bufferTimeoutSeconds, in: 10...60, step: 5)
                Stepper("跳过片头：\(appState.settings.skipIntroSeconds) 秒", value: $appState.settings.skipIntroSeconds, in: 0...180, step: 10)
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("配置订阅拉取 UA（默认 okhttp/3.12.13）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("okhttp/3.12.13", text: $appState.settings.configFetchUA)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("站点 / 爬虫 / 播放器默认 UA（安卓 WebView 伪装）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("Android WebView UA", text: $appState.settings.defaultSiteUA, axis: .vertical)
                        .font(.caption.monospaced())
                        .lineLimit(3...5)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button("恢复默认双轨 UA") {
                    appState.settings.configFetchUA = AppSettings.defaultConfigUA
                    appState.settings.defaultSiteUA = AppSettings.defaultMediaUA
                    appState.saveSettings()
                }
            } header: {
                Text("双轨 UA 策略")
            } footer: {
                Text("配置拉取默认使用 okhttp/3.12.13 以兼容饭太硬图片伪装配置；站点、爬虫与播放器默认伪装安卓 WebView UA，并自动遵守站点级 header/ua 覆盖。")
            }

            Section("字幕设置（MPV / libass + 思源黑体）") {
                HStack {
                    Text("字幕大小：\(Int(appState.settings.subtitleFontSize)) 号")
                    Slider(value: $appState.settings.subtitleFontSize, in: 14...34, step: 1)
                }
                Picker("字幕颜色", selection: $appState.settings.subtitleColor) {
                    ForEach(SubtitleColorPreset.allCases) { c in
                        Text(c.rawValue).tag(c)
                    }
                }
                Toggle("字幕描边阴影", isOn: $appState.settings.subtitleOutlineEnabled)
            }

            Section("自动更新与缓存") {
                Toggle("启动时检查新版本", isOn: $appState.settings.checkUpdatesOnLaunch)
                TextField("GitHub 仓库 (owner/repo)", text: $appState.settings.githubReleaseRepo)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button(cacheCleared ? "缓存已清理" : "清理网络与 JS 规则缓存") {
                    appState.clearCaches()
                    cacheCleared = true
                }
            }
        }
        .navigationTitle("播放与偏好设置")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: appState.settings) { _ in
            appState.saveSettings()
        }
    }
}
