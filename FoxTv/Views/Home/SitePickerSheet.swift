import SwiftUI

/// “选择首页”弹窗：切换当前站点，清晰区分 CMS / JS / 原生网盘 / Jar(仅安卓)
struct SitePickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showOnlySupported = true

    private var filteredSites: [TVBoxSite] {
        let all = appState.config?.sites ?? []
        if showOnlySupported {
            return all.filter { $0.capability.isSupportedOniOS }
        }
        return all
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("仅显示 iOS 可用源（CMS / JS / 原生网盘）", isOn: $showOnlySupported)
                }

                Section("站点列表（共 \(filteredSites.count) 个）") {
                    ForEach(filteredSites) { site in
                        Button {
                            appState.selectSite(site)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(site.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(site.capability.isSupportedOniOS ? .primary : .secondary)
                                    Text(site.key)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(site.capability.badgeText)
                                    .font(.caption2.bold())
                                    .foregroundColor(badgeColor(site.capability))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(badgeColor(site.capability).opacity(0.16), in: Capsule())

                                if appState.activeSite?.key == site.key {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择首页站点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func badgeColor(_ cap: SiteCapability) -> Color {
        switch cap {
        case .cms: return .green
        case .drpyJS: return .blue
        case .cloudNative: return .orange
        case .bilibili: return .pink
        case .t4Remote: return .purple
        case .jarUnsupported: return .gray
        }
    }
}
