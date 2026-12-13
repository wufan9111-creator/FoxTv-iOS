import SwiftUI

/// 多源并发聚合搜索视图（支持合并去重、按清晰度优先 / 响应速度优先排序）
struct SearchView: View {
    @EnvironmentObject private var appState: AppState
    let initialKeyword: String

    @State private var keyword: String = ""
    @State private var results: [VideoItem] = []
    @State private var isSearching = false
    @State private var sortByQualityFirst = true
    @State private var hasSearched = false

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
                            Task { await runSearch() }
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
                    Task { await runSearch() }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            HStack {
                Text("共 \(results.count) 条聚合结果")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Picker("排序", selection: $sortByQualityFirst) {
                    Text("清晰度优先").tag(true)
                    Text("速度优先").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
                .onChange(of: sortByQualityFirst) { _ in
                    if hasSearched {
                        Task { await runSearch() }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            if isSearching {
                Spacer()
                ProgressView("正在并发搜索所有可用站点与 4K 网盘...")
                Spacer()
            } else if results.isEmpty && hasSearched {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("未找到相关影视资源")
                        .foregroundColor(.secondary)
                    Text("建议导入含 CMS / JS 源的订阅配置，或在「我的 → 网盘 4K」登录后使用盘搜")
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
                            AsyncImage(url: URL(string: item.posterURL)) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    Color.white.opacity(0.08)
                                        .overlay(Image(systemName: "film").foregroundColor(.secondary))
                                }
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
                await runSearch()
            }
        }
    }

    private func runSearch() async {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        hasSearched = true
        let sites = appState.config?.sites ?? []
        results = await SiteEngine.aggregateSearch(
            keyword: q,
            sites: sites,
            sortByQualityFirst: sortByQualityFirst
        )
        isSearching = false
    }
}
