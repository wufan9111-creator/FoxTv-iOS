import SwiftUI

/// 「我的」Tab：品牌信息、TVBox 订阅配置管理、网盘 4K、观看历史、收藏、设置与更新检查
struct ProfileView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showConfigImport = false

    var body: some View {
        NavigationStack {
            List {
                // 品牌卡片
                Section {
                    HStack(spacing: 14) {
                        Image("FoxLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 14))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fox影视 (FoxTv)")
                                .font(.title3.bold())
                            Text("版本 \(UpdateChecker.currentVersion) · 纯净无广告 · 零追踪")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }

                // 发现新版本横幅
                if let update = appState.availableUpdate {
                    Section("发现新版本") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("新版本 v\(update.version) 已发布")
                                .font(.headline)
                                .foregroundColor(.accentColor)
                            Text(update.notes)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(3)
                            if let url = update.downloadURL {
                                Link("前往 GitHub Releases 下载 IPA", destination: url)
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                // 配置订阅
                Section("TVBox 订阅配置") {
                    Button {
                        showConfigImport = true
                    } label: {
                        HStack {
                            Label("配置订阅地址", systemImage: "link.badge.plus")
                            Spacer()
                            if appState.isLoadingConfig {
                                ProgressView()
                            } else {
                                Text("\(appState.usableSites.count) 个可用站点")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Button {
                        Task { await appState.importConfig(from: appState.configURL) }
                    } label: {
                        Label("热更新外部订阅与 JS 源", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Button {
                        appState.resetToBuiltInSources()
                    } label: {
                        Label("恢复内置纯净站源", systemImage: "sparkles")
                    }
                }

                // 核心功能入口
                Section("核心功能") {
                    NavigationLink {
                        LiveChannelsView()
                    } label: {
                        HStack {
                            Label("电视直播（含饭太硬 5 路直播源）", systemImage: "tv")
                            Spacer()
                            Text("\(appState.config.lives.count) 路")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    NavigationLink {
                        CloudDriveView()
                    } label: {
                        HStack {
                            Label("网盘 4K 管理（夸克 / 阿里 / UC）", systemImage: "icloud.and.arrow.down")
                            Spacer()
                            Text("\(appState.cloudAccounts.count) 已登录")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    NavigationLink {
                        WatchHistoryListView()
                    } label: {
                        HStack {
                            Label("观看历史", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Text("\(appState.watchHistory.count)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    NavigationLink {
                        FavoritesListView()
                    } label: {
                        HStack {
                            Label("我的收藏", systemImage: "heart")
                            Spacer()
                            Text("\(appState.favorites.count)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                // 设置
                Section("播放与偏好") {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("播放、双轨 UA 与字幕设置", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showConfigImport) {
                ConfigImportSheet()
                    .environmentObject(appState)
            }
        }
    }
}

struct WatchHistoryListView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        List(appState.watchHistory) { item in
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                Text("\(item.siteName) · \(item.episodeName) · 已看 \(Int(item.positionSeconds / 60)) 分钟")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("观看历史")
    }
}

struct FavoritesListView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        List(appState.favorites) { item in
            NavigationLink {
                VideoDetailView(item: VideoItem(
                    id: item.vodId,
                    siteKey: item.siteKey,
                    siteName: item.siteName,
                    title: item.title,
                    posterURL: item.posterURL,
                    remarks: item.remarks
                ))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                    Text("\(item.siteName) · \(item.remarks)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("我的收藏")
    }
}
