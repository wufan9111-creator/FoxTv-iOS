import SwiftUI
import UIKit
#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

/// 基于 MobileVLCKit 的全格式播放器内核（与 AVPlayer、MPV 构成三内核自由切换）
/// 自动注入双轨安卓 UA、Referer、Cookie、网络缓冲与超时参数
struct VLCPlayerSurfaceView: UIViewRepresentable {
    @ObservedObject var controller: PlayerController
    let settings: AppSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.sync(controller: controller, settings: settings)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject {
        private weak var controller: PlayerController?
        private var loadedURL: URL?

        #if canImport(MobileVLCKit)
        private let player = VLCMediaPlayer()
        #endif

        init(controller: PlayerController) {
            self.controller = controller
            super.init()
        }

        func attach(to view: UIView) {
            #if canImport(MobileVLCKit)
            player.drawable = view
            player.delegate = self
            #else
            Task { @MainActor in
                controller?.switchKernel(to: .avplayer)
            }
            #endif
        }

        @MainActor
        func sync(controller: PlayerController, settings: AppSettings) {
            self.controller = controller
            #if canImport(MobileVLCKit)
            if let url = controller.resolvedStreamURL, url != loadedURL {
                loadedURL = url
                load(url: url, headers: controller.streamHeaders, settings: settings)
            }

            if let seek = controller.pendingSeekTime {
                let targetMs = Int32(max(0, seek * 1000))
                player.time = VLCTime(int: targetMs)
                Task { @MainActor in
                    controller.pendingSeekTime = nil
                }
            }

            if controller.isPlaying {
                if !player.isPlaying && player.media != nil {
                    player.play()
                }
                if abs(Double(player.rate) - controller.playbackRate) > 0.05 {
                    player.rate = Float(controller.playbackRate)
                }
            } else {
                if player.isPlaying {
                    player.pause()
                }
            }
            #endif
        }

        #if canImport(MobileVLCKit)
        private func load(url: URL, headers: [String: String], settings: AppSettings) {
            let media = VLCMedia(url: url)
            let cachingMs = max(1000, min(15000, settings.bufferTimeoutSeconds * 150))
            var options: [String: Any] = [
                "network-caching": cachingMs,
                "http-reconnect": true,
                "avcodec-hw": "any"
            ]

            if let ua = headers["User-Agent"], !ua.isEmpty {
                options["http-user-agent"] = ua
            }
            if let referer = headers["Referer"], !referer.isEmpty {
                options["http-referrer"] = referer
            }
            if let cookie = headers["Cookie"], !cookie.isEmpty {
                media.addOption(":http-cookies=\(cookie)")
            }

            media.addOptions(options)
            player.media = media
            player.play()
        }
        #endif

        func teardown() {
            #if canImport(MobileVLCKit)
            player.stop()
            player.delegate = nil
            player.drawable = nil
            #endif
        }
    }
}

#if canImport(MobileVLCKit)
extension VLCPlayerSurfaceView.Coordinator: VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        let state = player.state
        Task { @MainActor in
            guard let controller = self.controller else { return }
            switch state {
            case .buffering, .opening:
                controller.isBuffering = true
            case .playing:
                controller.isBuffering = false
            case .ended:
                controller.handlePlaybackFinished()
            case .error:
                controller.handlePlaybackFailed("VLC 播放出错，请重试或切换其他内核")
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        let currentMs = player.time.intValue
        let totalMs = player.media?.length.intValue ?? 0
        Task { @MainActor in
            guard let controller = self.controller else { return }
            if currentMs >= 0 {
                controller.currentTime = Double(currentMs) / 1000.0
            }
            if totalMs > 0 {
                controller.duration = Double(totalMs) / 1000.0
            }
            controller.isBuffering = false
        }
    }
}
#endif
