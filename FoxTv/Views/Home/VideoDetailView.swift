import SwiftUI

struct VideoDetailView: View {
    @EnvironmentObject private var appState: AppState
    let item: VideoItem

    @State private var detail: VideoDetail?
    @State private var selectedRouteIndex = 0
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var configCenterTarget: IdentifiableURL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                if isLoading {
                    ProgressView("正在加载剧集与线路...")
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else if let errorMessage {
                    VStack(spacing: 10) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        HStack(spacing: 12) {
                            Button("重新加载") {
                                Task { await loadDetail() }
                            }
                            .buttonStyle(.borderedProminent)

                            if errorMessage.contains("配置中心") {
                                Button("打开配置中心") {
                                    Task { await openConfigCenter(hint: errorMessage) }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                } else if let detail {
                    if !detail.synopsis.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("简介")
                                .font(.headline)
                            Text(detail.synopsis)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .lineSpacing(4)

                            if detail.synopsis.contains("配置中心") || detail.remarks.contains("配置中心") ||
                               CatPawOpenRuntime.extractConfigCenterURL(from: detail.synopsis + "\n" + detail.remarks) != nil {
                                Button {
                                    Task { await openConfigCenter(hint: detail.synopsis + "\n" + detail.remarks) }
                                } label: {
                                    Label("打开猫源配置中心", systemImage: "safari")
                                }
                                .buttonStyle(.borderedProminent)
                                .padding(.top, 6)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    if !detail.routes.isEmpty {
                        routeAndEpisodesSection(detail: detail)
                    } else {
                        Text("该片源暂无可播放线路")
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDetail()
        }
        .sheet(item: $configCenterTarget) { target in
            InAppWebViewSheet(url: target.url, title: "猫源配置中心")
        }
    }

    private func openConfigCenter(hint: String) async {
        let configSite = appState.config.sites.first(where: { $0.isConfigCenterSite })
            ?? appState.config.sites.first(where: { $0.key == item.siteKey })
        if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: configSite, hintText: hint) {
            configCenterTarget = IdentifiableURL(url: url)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 14) {
            let site = appState.config.sites.first(where: { $0.key == item.siteKey })
            CachedAsyncImage(
                urlString: detail?.posterURL ?? item.posterURL,
                siteUA: site?.ua,
                siteHeaders: site?.headers
            ) {
                Color.white.opacity(0.08)
            }
            .frame(width: 112, height: 158)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                Text(detail?.title ?? item.title)
                    .font(.title3.bold())
                    .lineLimit(2)

                Text("来源：\(item.siteName)")
                    .font(.caption)
                    .foregroundColor(.accentColor)

                if let remarks = detail?.remarks ?? (item.remarks.isEmpty ? nil : item.remarks), !remarks.isEmpty {
                    Text(remarks)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if let detail, !detail.actor.isEmpty {
                    Text("主演：\(detail.actor)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    if let detail, !detail.routes.isEmpty {
                        Button {
                            play(detail: detail, routeIdx: selectedRouteIndex, epIdx: 0)
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundColor(.white)
                        }
                    }

                    Button {
                        appState.toggleFavorite(FavoriteItem(
                            siteKey: item.siteKey,
                            siteName: item.siteName,
                            vodId: item.id,
                            title: item.title,
                            posterURL: item.posterURL,
                            remarks: item.remarks,
                            addedAt: Date()
                        ))
                    } label: {
                        let fav = appState.isFavorite(siteKey: item.siteKey, vodId: item.id)
                        Image(systemName: fav ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundColor(fav ? .red : .white)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func routeAndEpisodesSection(detail: VideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("播放线路")
                .font(.headline)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(detail.routes.enumerated()), id: \.offset) { idx, route in
                        Button(route.name) {
                            selectedRouteIndex = idx
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            idx == selectedRouteIndex ? Color.accentColor : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)
            }

            let safeIdx = min(selectedRouteIndex, detail.routes.count - 1)
            let episodes = detail.routes[safeIdx].episodes

            Text("选集（共 \(episodes.count) 集）")
                .font(.headline)
                .padding(.horizontal, 16)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(Array(episodes.enumerated()), id: \.offset) { epIdx, ep in
                    Button {
                        play(detail: detail, routeIdx: safeIdx, epIdx: epIdx)
                    } label: {
                        Text(ep.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundColor(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func loadDetail() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let site = appState.config.sites.first(where: { $0.key == item.siteKey }) ?? TVBoxSite(
            key: item.siteKey,
            name: item.siteName,
            type: 3,
            api: CloudDriveService.shared.isCloudShareURL(item.id) ? "pan_native" : "",
            ext: nil,
            extDict: nil,
            searchable: true,
            quickSearch: true,
            changeable: false,
            playerType: nil,
            timeout: 15,
            ua: nil,
            headers: nil
        )

        do {
            self.detail = try await SiteEngine.fetchDetail(site: site, vodId: item.id)
        } catch {
            self.errorMessage = "加载详情失败：\(error.localizedDescription)"
        }
    }

    private func play(detail: VideoDetail, routeIdx: Int, epIdx: Int) {
        let site = appState.config.sites.first(where: { $0.key == detail.siteKey })
        appState.activePlayback = PlaybackRequest(
            title: detail.title,
            siteKey: detail.siteKey,
            siteName: detail.siteName,
            vodId: detail.id,
            posterURL: detail.posterURL,
            routes: detail.routes,
            initialRouteIndex: routeIdx,
            initialEpisodeIndex: epIdx,
            customUA: site?.ua,
            customHeaders: site?.headers
        )
    }
}
