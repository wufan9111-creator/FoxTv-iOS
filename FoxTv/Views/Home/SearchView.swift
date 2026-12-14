import SwiftUI

/// 影视大类下的极简来源过滤
private enum MovieSourceFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case instant = "秒播"
    case cloud4K = "4K网盘"

    var id: String { rawValue }
}

/// 聚合搜索视图：顶部搜索栏 + 状态条；下方「左侧 4 大类窄边栏（76pt）+ 右侧实时结果」左右分栏布局
struct SearchView: View {
    @EnvironmentObject private var appState: AppState
    let initialKeyword: String

    @State private var keyword: String = ""
    @State private var activeKeyword: String = ""
    @State private var selectedCategory: SearchCategory = .movies
    @State private var movieFilter: MovieSourceFilter = .all

    @State private var categorizedResults: [SearchCategory: [VideoItem]] = [:]
    @State private var seenKeys = Set<String>()
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>?

    init(initialKeyword: String = "") {
        self.initialKeyword = initialKeyword
    }

    private var totalCount: Int {
        categorizedResults.values.reduce(0) { $0 + $1.count }
    }

    private var currentCategoryItems: [VideoItem] {
        let base = categorizedResults[selectedCategory] ?? []
        guard selectedCategory == .movies, movieFilter != .all else {
            return base
        }
        let sites = appState.searchableSites
        let panKeys = Set(sites.filter { $0.isCloudPanSite || $0.isHiddenPanSearchSite }.map(\.key))
        switch movieFilter {
        case .all:
            return base
        case .instant:
            return base.filter { !panKeys.contains($0.siteKey) }
        case .cloud4K:
            return base.filter { panKeys.contains($0.siteKey) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            statusBar
            Divider().background(Color.white.opacity(0.08))

            // 左右分栏：左侧 76pt 固定窄边栏 + 右侧实时结果主区域
            HStack(spacing: 0) {
                leftCategorySidebar
                    .frame(width: 76)
                    .background(Color.white.opacity(0.03))

                Divider().background(Color.white.opacity(0.08))

                rightResultsPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
        .navigationTitle("聚合搜索")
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

    // MARK: - 顶部搜索栏与状态条

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("输入片名 / 动漫 / 主播 / 歌曲", text: $keyword)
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
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var statusBar: some View {
        HStack(spacing: 6) {
            if isSearching {
                ProgressView()
                    .controlSize(.mini)
                Text("正在实时聚搜（共找到 \(totalCount) 条）")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if hasSearched {
                Text("共找到 \(totalCount) 条相关结果 · 当前「\(selectedCategory.rawValue)」\(currentCategoryItems.count) 条")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("支持全站并发流式搜索，自动剔除低画质与无关凑数结果")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    // MARK: - 左侧 4 大类边栏

    private var leftCategorySidebar: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(SearchCategory.allCases) { cat in
                    let isSelected = (selectedCategory == cat)
                    let count = categorizedResults[cat]?.count ?? 0

                    Button {
                        selectedCategory = cat
                    } label: {
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(isSelected ? Color.accentColor : Color.clear)
                                .frame(width: 3, height: 28)
                                .clipShape(Capsule())

                            VStack(spacing: 3) {
                                Text(cat.rawValue)
                                    .font(.subheadline.weight(isSelected ? .bold : .regular))
                                    .foregroundColor(isSelected ? .white : .secondary)
                                    .lineLimit(1)

                                if count > 0 || hasSearched {
                                    Text("\(count)")
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .foregroundColor(isSelected ? .accentColor : .secondary.opacity(0.8))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(
                                            isSelected ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.06),
                                            in: Capsule()
                                        )
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .background(isSelected ? Color.white.opacity(0.08) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: - 右侧实时结果主区域

    private var rightResultsPane: some View {
        VStack(spacing: 0) {
            // 「影视」分类顶部极简来源过滤胶囊（全部 / 秒播 / 4K网盘）
            if selectedCategory == .movies {
                HStack(spacing: 8) {
                    ForEach(MovieSourceFilter.allCases) { filter in
                        let selected = (movieFilter == filter)
                        Button {
                            movieFilter = filter
                        } label: {
                            Text(filter.rawValue)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundColor(selected ? .white : .secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? Color.accentColor : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            let items = currentCategoryItems

            if isSearching && items.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在搜索「\(selectedCategory.rawValue)」...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else if items.isEmpty && hasSearched && !isSearching {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundColor(.secondary)
                    Text("「\(selectedCategory.rawValue)」暂无相关结果")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    if selectedCategory == .movies && movieFilter != .all {
                        Button("查看全部影视来源") {
                            movieFilter = .all
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    } else {
                        Text("可切换左侧其他分类查看，或精简搜索词重试")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                }
                Spacer()
            } else if !hasSearched {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.largeTitle)
                        .foregroundColor(.accentColor.opacity(0.8))
                    Text("输入关键词开始全站聚合搜索")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                List(items) { item in
                    NavigationLink {
                        VideoDetailView(item: item)
                    } label: {
                        searchResultRow(item: item)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func searchResultRow(item: VideoItem) -> some View {
        HStack(spacing: 10) {
            CachedAsyncImage(urlString: item.posterURL) {
                Color.white.opacity(0.08)
                    .overlay(Image(systemName: "film").foregroundColor(.secondary))
            }
            .frame(width: 52, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)

                HStack(spacing: 5) {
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
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 流式并发聚搜执行

    private func startStreamSearch() {
        searchTask?.cancel()
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        activeKeyword = q
        categorizedResults = [:]
        seenKeys.removeAll()
        isSearching = true
        hasSearched = true

        let sites = appState.searchableSites
        let siteCategoryMap: [String: SearchCategory] = Dictionary(
            uniqueKeysWithValues: sites.map { ($0.key, $0.searchCategory) }
        )

        searchTask = Task {
            let stream = SiteEngine.aggregateSearchStream(
                keyword: q,
                sites: sites,
                perSiteTimeoutSeconds: 8.0
            )
            for await batch in stream {
                if Task.isCancelled { break }
                var touchedCategories = Set<SearchCategory>()

                for item in batch {
                    let dedupeKey = "\(item.siteKey)::\(item.title.lowercased())"
                    guard seenKeys.insert(dedupeKey).inserted else { continue }
                    let cat = siteCategoryMap[item.siteKey] ?? .movies
                    categorizedResults[cat, default: []].append(item)
                    touchedCategories.insert(cat)
                }

                for cat in touchedCategories {
                    if let current = categorizedResults[cat] {
                        categorizedResults[cat] = SiteEngine.sortResults(
                            current,
                            keyword: q,
                            category: cat,
                            sites: sites
                        )
                    }
                }
            }
            if !Task.isCancelled {
                isSearching = false
            }
        }
    }
}
