import SwiftUI
import UIKit

/// 轻量级内存图片缓存（避免海报墙滚动闪烁与重复拉取）
final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 250
        c.totalCostLimit = 64 * 1024 * 1024 // 64MB
        return c
    }()

    private init() {}

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func setImage(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// 自定义异步海报加载组件：100% 通过 DualTrackNetwork 注入安卓 WebView UA 与 Referer，彻底解决防盗链图片不显示问题
struct CachedAsyncImage<Placeholder: View>: View {
    let urlString: String
    let siteUA: String?
    let siteHeaders: [String: String]?
    let contentMode: ContentMode
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var uiImage: UIImage?
    @State private var loadedURL: String = ""

    init(
        urlString: String,
        siteUA: String? = nil,
        siteHeaders: [String: String]? = nil,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.urlString = urlString
        self.siteUA = siteUA
        self.siteHeaders = siteHeaders
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: urlString) {
            await loadImage()
        }
    }

    @MainActor
    private func loadImage() async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            uiImage = nil
            return
        }
        if loadedURL == trimmed, uiImage != nil { return }

        if let cached = ImageMemoryCache.shared.image(for: trimmed) {
            self.uiImage = cached
            self.loadedURL = trimmed
            return
        }

        guard let url = DualTrackNetwork.shared.normalizedURL(from: trimmed) else { return }

        do {
            let (data, http) = try await DualTrackNetwork.shared.fetchData(
                url: url,
                track: .mediaOrSite,
                siteUA: siteUA,
                siteHeaders: siteHeaders,
                timeout: 15
            )
            guard (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data) else { return }
            ImageMemoryCache.shared.setImage(image, for: trimmed)
            self.uiImage = image
            self.loadedURL = trimmed
        } catch {
            // 加载失败保持占位视图
        }
    }
}
