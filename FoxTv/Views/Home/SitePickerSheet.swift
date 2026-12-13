import SwiftUI

/// 极简“选择首页”弹窗（对标安卓端 Fox影视选源列表：无多余开关与花哨标签，干净列出所有可用站源）
struct SitePickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(appState.usableSites) { site in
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
            .listStyle(.insetGrouped)
            .navigationTitle("选择首页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
