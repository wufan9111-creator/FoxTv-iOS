import SwiftUI

/// 网盘 4K 管理视图：夸克 / 阿里云盘 / UC 网盘扫码登录（Token 仅存本机 Keychain）与 4K 原画播放
struct CloudDriveView: View {
    @EnvironmentObject private var appState: AppState
    @State private var loginDrive: CloudDriveType?
    @State private var browsingDrive: CloudDriveType?
    @State private var files: [CloudFileItem] = []
    @State private var folderStack: [(id: String, name: String)] = [("0", "根目录")]
    @State private var isLoadingFiles = false
    @State private var statusMessage: String?
    @State private var configCenterTarget: IdentifiableURL?
    @State private var showClearConfirm = false
    @State private var isClearing = false

    var body: some View {
        List {
            // 猫源统一配置中心入口
            Section {
                Button {
                    Task { await openCatPawConfigCenter() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "safari.fill")
                            .font(.title2)
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("打开猫源配置中心登录")
                                .font(.headline)
                                .foregroundColor(.primary)
                            Text("内嵌网页直接登录夸克 / UC / 百度 / 115 等全网盘")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("推荐方式 · 统一配置中心")
            }

            Section {
                ForEach(CloudDriveType.allCases) { drive in
                    let account = appState.cloudAccounts.first { $0.drive == drive }
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive.fill.badge.icloud")
                            .font(.title2)
                            .foregroundColor(.accentColor)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(drive.displayName)
                                .font(.headline)
                            Text(account?.isLoggedIn == true ? "已登录（Token 仅保存在本机 Keychain）" : "未登录 · 点击扫码授权")
                                .font(.caption)
                                .foregroundColor(account?.isLoggedIn == true ? .green : .secondary)
                        }

                        Spacer()

                        if account?.isLoggedIn == true {
                            Button("浏览") {
                                browsingDrive = drive
                                folderStack = [("0", drive.displayName)]
                                Task { await loadFiles(drive: drive, parentId: "0") }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("退出") {
                                CloudDriveService.shared.removeAccount(for: drive)
                                appState.refreshCloudAccounts()
                                if browsingDrive == drive {
                                    browsingDrive = nil
                                    files = []
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                        } else {
                            Button("扫码登录") {
                                loginDrive = drive
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("我的网盘账号")
            } footer: {
                Text("优先推荐登录夸克网盘，配合盘搜与 App 内本地代理可无损播放 4K HDR / 杜比原画。")
            }

            if let drive = browsingDrive {
                Section {
                    if folderStack.count > 1 {
                        Button {
                            folderStack.removeLast()
                            if let last = folderStack.last {
                                Task { await loadFiles(drive: drive, parentId: last.id) }
                            }
                        } label: {
                            Label("返回上一级", systemImage: "arrow.uturn.backward")
                        }
                    }

                    if isLoadingFiles {
                        ProgressView("正在读取网盘文件...")
                    } else if files.isEmpty {
                        Text("当前目录为空或该网盘暂未开放目录直读")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(files) { file in
                            Button {
                                handleFileTap(file)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: file.isFolder ? "folder.fill" : (file.isVideo ? "film.fill" : "doc"))
                                        .foregroundColor(file.isFolder ? .orange : .accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.name)
                                            .font(.subheadline)
                                            .foregroundColor(.primary)
                                            .lineLimit(2)
                                        Text(file.formattedSize)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if file.isVideo {
                                        Text("4K 播放")
                                            .font(.caption2.bold())
                                            .foregroundColor(.accentColor)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("\(drive.displayName) · \(folderStack.last?.name ?? "")")
                }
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
                            Label("清除所有网盘账号与登录状态", systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .disabled(isClearing)
            } footer: {
                Text("将同时清空本机 Keychain 凭证、内嵌网页 Cookie/存储以及猫源本地持久化配置。")
            }
        }
        .navigationTitle("网盘 4K 管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $loginDrive) { drive in
            QRLoginSheet(drive: drive)
                .environmentObject(appState)
        }
        .sheet(item: $configCenterTarget) { target in
            InAppWebViewSheet(url: target.url, title: "猫源配置中心")
        }
        .alert("确认清除所有网盘账号？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认清除", role: .destructive) {
                Task {
                    isClearing = true
                    browsingDrive = nil
                    files = []
                    await appState.clearAllCloudAccountsAndWebData()
                    isClearing = false
                    statusMessage = "已彻底清除所有网盘账号、网页 Cookie 与猫源本地配置"
                }
            }
        } message: {
            Text("清除后需重新扫码或通过配置中心登录网盘账号。")
        }
    }

    private func openCatPawConfigCenter() async {
        let configSite = appState.config.sites.first(where: { $0.isConfigCenterSite })
            ?? appState.config.sites.first(where: { $0.capability == .catPawOpen })
        if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: configSite) {
            configCenterTarget = IdentifiableURL(url: url)
        } else {
            statusMessage = "未检测到运行中的 CatPawOpen 猫源，请先在首页左上角切换至「主用源二（一/二/三）」"
        }
    }

    private func loadFiles(drive: CloudDriveType, parentId: String) async {
        isLoadingFiles = true
        statusMessage = nil
        defer { isLoadingFiles = false }
        do {
            files = try await CloudDriveService.shared.listFiles(drive: drive, parentId: parentId)
        } catch {
            files = []
            statusMessage = "读取目录失败：\(error.localizedDescription)"
        }
    }

    private func handleFileTap(_ file: CloudFileItem) {
        if file.isFolder {
            folderStack.append((file.id, file.name))
            Task { await loadFiles(drive: file.drive, parentId: file.id) }
            return
        }
        guard file.isVideo else { return }
        Task {
            statusMessage = "正在获取 4K 原画直链..."
            do {
                let (url, headers) = try await CloudDriveService.shared.fetchDirectDownloadURL(drive: file.drive, fileId: file.id)
                statusMessage = nil
                let ep = VideoEpisode(name: file.name, url: url.absoluteString)
                appState.activePlayback = PlaybackRequest(
                    title: file.name,
                    siteKey: "cloud_\(file.drive.rawValue)",
                    siteName: file.drive.displayName,
                    vodId: file.id,
                    routes: [VideoPlayRoute(name: "\(file.drive.displayName)原画", episodes: [ep])],
                    customHeaders: headers
                )
            } catch {
                statusMessage = "获取直链失败：\(error.localizedDescription)"
            }
        }
    }
}
