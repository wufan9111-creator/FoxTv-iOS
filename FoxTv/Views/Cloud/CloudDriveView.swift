import SwiftUI

/// 网盘 4K 管理视图（猫抓单主线架构）：
/// 统一通过 CatPawOpen 内嵌配置中心登录夸克 / UC / 百度 / 115 / 123 云盘，
/// 并提供一键清除所有网盘账号与登录状态，彻底避免两套网盘账号体系冲突。
struct CloudDriveView: View {
    @EnvironmentObject private var appState: AppState
    @State private var configCenterTarget: IdentifiableURL?
    @State private var statusMessage: String?
    @State private var showClearConfirm = false
    @State private var isClearing = false

    var body: some View {
        List {
            Section {
                Button {
                    Task { await openCatPawConfigCenter() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "safari.fill")
                            .font(.title2)
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("打开猫抓内嵌配置中心")
                                .font(.headline)
                                .foregroundColor(.primary)
                            Text("统一登录管理夸克 / UC / 百度 / 115 / 123 云盘 4K 账号")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } header: {
                Text("网盘 4K 统一登录")
            } footer: {
                Text("登录后所有猫源网盘站点（玩偶、木偶、蜡笔、盘迷等）自动共享登录状态，凭证仅保存在本机。")
            }

            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Section {
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    HStack {
                        Spacer()
                        if isClearing {
                            ProgressView()
                                .padding(.trailing, 6)
                            Text("正在清除...")
                        } else {
                            Label("一键清除网盘账号与登录状态", systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .disabled(isClearing)
            } footer: {
                Text("将同时清空内嵌网页 Cookie/存储、猫源本地持久化配置与残留 Keychain 凭证。")
            }
        }
        .navigationTitle("网盘 4K 管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $configCenterTarget) { target in
            InAppWebViewSheet(url: target.url, title: "猫源配置中心")
        }
        .alert("确认清除所有网盘账号？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认清除", role: .destructive) {
                Task {
                    isClearing = true
                    await appState.clearAllCloudAccountsAndWebData()
                    isClearing = false
                    statusMessage = "已彻底清除所有网盘登录状态、网页 Cookie 与猫源本地配置"
                }
            }
        } message: {
            Text("清除后需重新通过猫抓配置中心登录对应网盘账号。")
        }
    }

    private func openCatPawConfigCenter() async {
        statusMessage = nil
        let configSite = appState.config.sites.first(where: { $0.isConfigCenterSite })
            ?? appState.config.sites.first(where: { $0.capability == .catPawOpen })
        if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: configSite) {
            configCenterTarget = IdentifiableURL(url: url)
        } else {
            statusMessage = "未检测到运行中的 CatPawOpen 猫源，请先在首页左上角切换至「主用源二（一/二/三）」"
        }
    }
}
