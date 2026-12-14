import SwiftUI

/// 点击左上角 Logo 弹出的一体化极速切源面板
/// 1. 顶部内置猫源（主源一 / 主源一（备用一） / 主源一（备用二）），点一下直接切换生效；
/// 2. 下方当前可用站点列表，点「配置|中心」直接弹出内嵌配置中心网页，点其他站点立即切换并刷新首页。
struct SitePickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var configCenterTarget: IdentifiableURL?
    @State private var localNotice: String?

    var body: some View {
        NavigationStack {
            List {
                // 订阅源极速直切（点一下立刻生效，无需二次确认）
                Section {
                    ForEach(BuiltInSources.presetSubscriptions) { preset in
                        let isCurrent = appState.configURL == preset.url
                        Button {
                            guard !appState.isLoadingConfig else { return }
                            localNotice = nil
                            Task {
                                await appState.importConfig(from: preset.url)
                                if appState.configError == nil {
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                    Text(preset.subtitle)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if appState.isLoadingConfig && isCurrent {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                    }

                    if let err = appState.configError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    if let localNotice {
                        Text(localNotice)
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                } header: {
                    HStack {
                        Text("切换订阅源（点击直切）")
                        if appState.isLoadingConfig {
                            Spacer()
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }

                // 站点列表极速直切（点击「配置|中心」直接弹出内嵌配置中心）
                Section("选择站点（点击直切）") {
                    let activeKey = appState.activeSite?.key
                    ForEach(appState.usableSites) { site in
                        Button {
                            if site.isConfigCenterSite {
                                Task {
                                    if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: site) {
                                        configCenterTarget = IdentifiableURL(url: url)
                                    } else {
                                        localNotice = "暂未获取到配置中心地址，请先确保已切换至「主源一」"
                                    }
                                }
                            } else {
                                appState.selectSite(site)
                                dismiss()
                            }
                        } label: {
                            HStack {
                                Text(site.name)
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Spacer()
                                if site.isConfigCenterSite {
                                    Image(systemName: "safari")
                                        .font(.subheadline)
                                        .foregroundColor(.accentColor)
                                } else if activeKey == site.key {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("切换站源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $configCenterTarget) { target in
                InAppWebViewSheet(url: target.url, title: "猫源配置中心")
            }
        }
    }
}
