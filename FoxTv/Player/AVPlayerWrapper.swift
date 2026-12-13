import SwiftUI
import AVFoundation
import AVKit

/// 系统 AVPlayer 播放器封装（省电、支持自定义双轨 UA / Referer Header、AirPlay、画中画）
struct AVPlayerSurfaceView: UIViewControllerRepresentable {
    @ObservedObject var controller: PlayerController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.showsPlaybackControls = false
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.videoGravity = .resizeAspect
        context.coordinator.attach(to: vc)
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        context.coordinator.sync(controller: controller, vc: uiViewController)
    }

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject {
        private weak var controller: PlayerController?
        private var player: AVPlayer?
        private var loadedURL: URL?
        private var timeObserver: Any?
        private var statusObserver: NSKeyValueObservation?
        private var bufferObserver: NSKeyValueObservation?
        private var endObserver: NSObjectProtocol?

        init(controller: PlayerController) {
            self.controller = controller
        }

        func attach(to vc: AVPlayerViewController) {
            let player = AVPlayer()
            player.allowsExternalPlayback = true
            self.player = player
            vc.player = player
        }

        @MainActor
        func sync(controller: PlayerController, vc: AVPlayerViewController) {
            self.controller = controller
            guard let player else { return }

            if let url = controller.resolvedStreamURL, url != loadedURL {
                loadedURL = url
                load(url: url, headers: controller.streamHeaders)
            }

            if let seek = controller.pendingSeekTime {
                let target = CMTime(seconds: seek, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                Task { @MainActor in
                    controller.pendingSeekTime = nil
                }
            }

            if controller.isPlaying {
                if player.rate == 0 {
                    player.play()
                }
                if abs(Double(player.rate) - controller.playbackRate) > 0.05 {
                    player.rate = Float(controller.playbackRate)
                }
            } else {
                if player.rate != 0 {
                    player.pause()
                }
            }
        }

        private func load(url: URL, headers: [String: String]) {
            guard let player else { return }
            cleanupObservers()

            let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
            let asset = AVURLAsset(url: url, options: options)
            let item = AVPlayerItem(asset: asset)

            statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                Task { @MainActor in
                    guard let controller = self?.controller else { return }
                    switch item.status {
                    case .readyToPlay:
                        controller.isBuffering = false
                        let dur = item.duration.seconds
                        if dur.isFinite && dur > 0 {
                            controller.duration = dur
                        }
                    case .failed:
                        let msg = item.error?.localizedDescription ?? "AVPlayer 无法解码当前流，建议切换 MPV 内核"
                        controller.handlePlaybackFailed(msg)
                    default:
                        break
                    }
                }
            }

            bufferObserver = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
                Task { @MainActor in
                    self?.controller?.isBuffering = !item.isPlaybackLikelyToKeepUp
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.controller?.handlePlaybackFinished()
                }
            }

            player.replaceCurrentItem(with: item)

            let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                Task { @MainActor in
                    guard let controller = self?.controller else { return }
                    let sec = time.seconds
                    if sec.isFinite && sec >= 0 {
                        controller.currentTime = sec
                    }
                    if let dur = player.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                        controller.duration = dur
                    }
                }
            }

            player.play()
        }

        private func cleanupObservers() {
            if let timeObserver, let player {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
            statusObserver?.invalidate()
            statusObserver = nil
            bufferObserver?.invalidate()
            bufferObserver = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
        }

        func teardown() {
            cleanupObservers()
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}
