import SwiftUI

/// 点击左上角 Logo 弹出的一体化极速切源面板
/// 1. 顶部直接展示内置订阅源（主用源二（一）/（二）/（三）、饭太硬主配置），点一下直接切换并加载，无需再点“确定导入”
/// 2. 下方直接展示当前所有可用站点，点一下直接切换并关闭弹窗，首页立即刷新
struct SitePickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // 订阅源极速直切（点一下立刻生效，无需二次确认）
                Section {
                    ForEach(BuiltInSources.presetSubscriptions) { preset in
                        let isCurrent = appState.configURL == preset.url
                        Button {
                            guard !appState.isLoadingConfig else { return }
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

                // 站点列表极速直切（点一下立刻切换并关闭）
                Section("选择站点（点击直切）") {
                    ForEach(appState.usableSites) { site in
                        Button {
                            appState.selectSite(site)
                            dismiss()
                        } label: {
                            HStack {
                                Text(site.name)
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Spacer()
                                if appState.activeSite?.key == site.key {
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
        }
    }
}
