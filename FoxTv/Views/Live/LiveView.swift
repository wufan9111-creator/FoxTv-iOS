import SwiftUI

/// 电视直播 Tab：支持多 M3U / TXT 直播源切换（完美兼容饭太硬 5 路直播源与独立 UA）、分组与搜索
struct LiveView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedSourceIndex = 0
    @State private var channels: [LiveChannel] = []
    @State private var selectedGroup: String = "全部"
    @State private var searchText: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var sources: [TVBoxLiveSource] {
        appState.config?.lives ?? []
    }

    private var groups: [String] {
        var list = ["全部"]
        var seen = Set<String>(["全部"])
        for ch in channels {
            if seen.insert(ch.group).inserted {
                list.append(ch.group)
            }
        }
        return list
    }

    private var filteredChannels: [LiveChannel] {
        channels.filter { ch in
            let matchGroup = (selectedGroup == "全部" || ch.group == selectedGroup)
            let matchSearch = searchText.isEmpty || ch.name.localizedCaseInsensitiveContains(searchText)
            return matchGroup && matchSearch
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !sources.isEmpty {
                    sourceStrip
                }

                if groups.count > 1 {
                    groupStrip
                }

                if isLoading {
                    Spacer()
                    ProgressView("正在加载直播频道...")
                    Spacer()
                } else if let errorMessage {
                    Spacer()
                    VStack(spacing: 10) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("重试") {
                            Task { await loadCurrentSource() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                } else if filteredChannels.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "tv")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text(sources.isEmpty ? "当前配置未包含直播源" : "没有匹配的频道")
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                } else {
                    List(filteredChannels) { channel in
                        Button {
                            play(channel: channel)
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: channel.logo.flatMap(URL.init(string:))) { phase in
                                    switch phase {
                                    case .success(let img): img.resizable().scaledToFit()
                                    default: Image(systemName: "tv.fill").foregroundColor(.accentColor)
                                    }
                                }
                                .frame(width: 36, height: 36)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(channel.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.primary)
                                    Text(channel.group)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("直播")
            .searchable(text: $searchText, prompt: "搜索直播频道")
            .task {
                if channels.isEmpty && !sources.isEmpty {
                    await loadCurrentSource()
                }
            }
            .onChange(of: selectedSourceIndex) { _ in
                Task { await loadCurrentSource() }
            }
            .onChange(of: appState.config?.lives.count) { _ in
                selectedSourceIndex = 0
                Task { await loadCurrentSource() }
            }
        }
    }

    private var sourceStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(sources.enumerated()), id: \.offset) { idx, src in
                    Button(src.name) {
                        selectedSourceIndex = idx
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        idx == selectedSourceIndex ? Color.accentColor : Color.white.opacity(0.08),
                        in: Capsule()
                    )
                    .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var groupStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groups, id: \.self) { g in
                    Button(g) {
                        selectedGroup = g
                    }
                    .font(.caption.weight(selectedGroup == g ? .bold : .regular))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        selectedGroup == g ? Color.white.opacity(0.22) : Color.white.opacity(0.06),
                        in: Capsule()
                    )
                    .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func loadCurrentSource() async {
        guard selectedSourceIndex < sources.count else {
            channels = []
            return
        }
        isLoading = true
        errorMessage = nil
        selectedGroup = "全部"
        defer { isLoading = false }

        do {
            channels = try await LiveM3UParser.fetchChannels(from: sources[selectedSourceIndex])
        } catch {
            channels = []
            errorMessage = "加载直播源失败：\(error.localizedDescription)"
        }
    }

    private func play(channel: LiveChannel) {
        let ep = VideoEpisode(name: channel.name, url: channel.url)
        let route = VideoPlayRoute(name: channel.group, episodes: [ep])
        appState.activePlayback = PlaybackRequest(
            title: channel.name,
            routes: [route],
            customUA: channel.ua,
            isLive: true
        )
    }
}
