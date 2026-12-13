import SwiftUI
import WebKit

/// 包装可识别的 URL 供 `.sheet(item:)` 使用
struct IdentifiableURL: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

/// App 内置网页弹窗（用于在前台直接打开 CatPawOpen 本地配置中心，如 http://127.0.0.1:<port>/website，
/// 避免跳转外部 Safari 导致 iOS 挂起后台 Node 进程）
struct InAppWebViewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String

    @State private var isLoading = true
    @State private var reloadTrigger = UUID()

    init(url: URL, title: String = "猫源配置中心") {
        self.url = url
        self.title = title
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WKWebViewContainer(url: url, isLoading: $isLoading, reloadTrigger: reloadTrigger)
                    .ignoresSafeArea(edges: .bottom)

                if isLoading {
                    ProgressView("正在打开配置中心...")
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        reloadTrigger = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }
}

private struct WKWebViewContainer: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    let reloadTrigger: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        var lastReloadTrigger: UUID = UUID()

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
    }
}
