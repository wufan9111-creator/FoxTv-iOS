import SwiftUI

/// 流式多源并发聚合搜索视图：哪个站点先搜到立刻实时展示，每站 8 秒独立超时，支持按清晰度/速度排序
struct SearchView: View {
    @EnvironmentObject private var appState: AppState
    let initialKeyword: String

    @State private var keyword: String = ""
    @State private var results: [VideoItem] = []
    @State private var seenKeys = Set<String>()
    @State private var isSearching = false
    @State private var sortByQualityFirst = true
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>?

    init(initialKeyword: String = "") {
        self.initialKeyword = initialKeyword
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("输入片名 / 演员 / 4K 盘搜关键词", text: $keyword)
                        .submitLabel(.search)
                        .onSubmit {
                            startStreamSearch()
                        }
                    if !keyword.isEmpty {
                        Button {
                            keyword = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                Button("搜索") {
                    startStreamSearch()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            HStack {
                HStack(spacing: 6) {
                    if isSearching {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(isSearching ? "正在实时聚搜（已找到 \(results.count) 条）" : "共 \(results.count) 条聚合结果")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Picker("排序", selection: $sortByQualityFirst) {
                    Text("清晰度优先").tag(true)
                    Text("速度优先").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
                .onChange(of: sortByQualityFirst) { _ in
                    results = SiteEngine.sortResults(results, sites: appState.searchableSites, sortByQualityFirst: sortByQualityFirst)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            if isSearching && results.isEmpty {
                Spacer()
                ProgressView("正在并发搜索所有可用站点（单站 8 秒超时）...")
                Spacer()
            } else if results.isEmpty && hasSearched && !isSearching {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("未找到相关影视资源")
                        .foregroundColor(.secondary)
                    Text("可尝试缩短片名关键词，或切换至「主源一」备用线路后重试")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Spacer()
            } else {
                List(results) { item in
                    NavigationLink {
                        VideoDetailView(item: item)
                    } label: {
                        HStack(spacing: 12) {
                            CachedAsyncImage(urlString: item.posterURL) {
                                Color.white.opacity(0.08)
                                    .overlay(Image(systemName: "film").foregroundColor(.secondary))
                            }
                            .frame(width: 58, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)

                                HStack(spacing: 6) {
                                    Text(item.siteName)
                                        .font(.caption2.weight(.medium))
                                        .foregroundColor(.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15), in: Capsule())

                                    if let res = item.resolutionTag {
                                        Text(res)
                                            .font(.caption2.bold())
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange, in: Capsule())
                                    }

                                    if let ms = item.latencyMs {
                                        Text("\(ms)ms")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(.green)
                                    }
                                }

                                if !item.remarks.isEmpty {
                                    Text(item.remarks)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("多源聚合搜索")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !initialKeyword.isEmpty && keyword.isEmpty {
                keyword = initialKeyword
                startStreamSearch()
            }
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    private func startStreamSearch() {
        searchTask?.cancel()
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        results = []
        seenKeys.removeAll()
        isSearching = true
        hasSearched = true

        let sites = appState.searchableSites
        searchTask = Task {
            let stream = SiteEngine.aggregateSearchStream(
                keyword: q,
                sites: sites,
                perSiteTimeoutSeconds: 8.0
            )
            for await batch in stream {
                if Task.isCancelled { break }
                var added = false
                for item in batch {
                    let dedupeKey = "\(item.siteKey)::\(item.title.lowercased())"
                    if seenKeys.insert(dedupeKey).inserted {
                        results.append(item)
                        added = true
                    }
                }
                if added {
                    results = SiteEngine.sortResults(results, sites: sites, sortByQualityFirst: sortByQualityFirst)
                }
            }
            if !Task.isCancelled {
                isSearching = false
            }
        }
    }
}
