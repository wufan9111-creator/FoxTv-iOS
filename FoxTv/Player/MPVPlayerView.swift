import SwiftUI
import UIKit
#if canImport(Libmpv)
import Libmpv
#endif

/// 基于 MPVKit (libmpv + FFmpeg + libass + libplacebo + libdovi + dav1d) 的高性能播放器视图
/// 支持 4K / HDR / 杜比视界 / MKV / HEVC / AV1 硬解，以及内嵌思源黑体 ASS 字幕渲染
struct MPVPlayerSurfaceView: UIViewRepresentable {
    @ObservedObject var controller: PlayerController
    let settings: AppSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> MPVMetalContainerView {
        let view = MPVMetalContainerView()
        view.backgroundColor = .black
        context.coordinator.setupMPV(on: view, settings: settings)
        return view
    }

    func updateUIView(_ uiView: MPVMetalContainerView, context: Context) {
        context.coordinator.sync(controller: controller, settings: settings)
    }

    static func dismantleUIView(_ uiView: MPVMetalContainerView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class MPVMetalContainerView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            metalLayer.framebufferOnly = true
            metalLayer.contentsScale = UIScreen.main.scale
            metalLayer.pixelFormat = .bgra8Unorm
            if #available(iOS 16.0, *) {
                metalLayer.wantsExtendedDynamicRangeContent = true
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// 横竖屏旋转或容器尺寸变化时实时同步 Metal drawableSize 与 contentsScale，防止黑屏/错位/冻结
        override func layoutSubviews() {
            super.layoutSubviews()
            let scale = window?.screen.scale ?? UIScreen.main.scale
            metalLayer.contentsScale = scale
            metalLayer.frame = bounds
            let newSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
            if metalLayer.drawableSize != newSize {
                metalLayer.drawableSize = newSize
            }
        }
    }

    final class Coordinator {
        private weak var controller: PlayerController?
        private var loadedURL: URL?
        private var lastSubtitleSize: Double = 20
        private var lastSubtitleColor: SubtitleColorPreset = .white
        private var isDestroyed = false

        #if canImport(Libmpv)
        private var mpv: OpaquePointer?
        private let eventQueue = DispatchQueue(label: "com.foxtv.mpv.events", qos: .userInitiated)
        #endif

        init(controller: PlayerController) {
            self.controller = controller
        }

        func setupMPV(on view: MPVMetalContainerView, settings: AppSettings) {
            #if canImport(Libmpv)
            guard let handle = mpv_create() else {
                Task { @MainActor in
                    controller?.handlePlaybackFailed("MPV 初始化失败，已自动回退")
                }
                return
            }
            self.mpv = handle

            // 绑定 CAMetalLayer 作为 gpu-next / MoltenVK + libplacebo 渲染目标
            var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(view.metalLayer).toOpaque()))
            mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)

            // 4K / HDR / 杜比视界 / 硬解核心配置
            setOption(handle, "vo", "gpu-next")
            setOption(handle, "gpu-api", "vulkan")
            setOption(handle, "gpu-context", "moltenvk")
            setOption(handle, "hwdec", "videotoolbox")
            setOption(handle, "target-colorspace-hint", "yes")
            setOption(handle, "tone-mapping", "auto")
            setOption(handle, "keep-open", "yes")
            setOption(handle, "cache", "yes")
            setOption(handle, "demuxer-max-bytes", "150MiB")
            setOption(handle, "demuxer-readahead-secs", "20")
            setOption(handle, "network-timeout", "\(max(10, settings.loadTimeoutSeconds))")

            // 内嵌开源中文字体（思源黑体 NotoSansSC），彻底避免中文/ASS 字幕方框乱码
            if let resourcePath = Bundle.main.resourcePath {
                setOption(handle, "sub-fonts-dir", resourcePath)
                setOption(handle, "osd-fonts-dir", resourcePath)
            }
            setOption(handle, "sub-font", "Noto Sans SC")
            setOption(handle, "sub-ass-force-margins", "yes")
            setOption(handle, "sub-auto", "fuzzy")
            applySubtitleStyle(handle, settings: settings)

            if mpv_initialize(handle) < 0 {
                mpv_terminate_destroy(handle)
                self.mpv = nil
                Task { @MainActor in
                    controller?.handlePlaybackFailed("MPV 渲染管线启动失败")
                }
                return
            }

            mpv_observe_property(handle, 1, "time-pos", MPV_FORMAT_DOUBLE)
            mpv_observe_property(handle, 2, "duration", MPV_FORMAT_DOUBLE)
            mpv_observe_property(handle, 3, "paused-for-cache", MPV_FORMAT_FLAG)
            mpv_observe_property(handle, 4, "eof-reached", MPV_FORMAT_FLAG)

            startEventLoop()
            #else
            Task { @MainActor in
                controller?.switchKernel(to: .avplayer)
            }
            #endif
        }

        @MainActor
        func sync(controller: PlayerController, settings: AppSettings) {
            self.controller = controller
            #if canImport(Libmpv)
            guard let mpv else { return }

            if let url = controller.resolvedStreamURL, url != loadedURL {
                loadedURL = url
                load(url: url, headers: controller.streamHeaders)
            }

            if let seek = controller.pendingSeekTime {
                let target = String(format: "%.2f", seek)
                command(mpv, ["seek", target, "absolute"])
                Task { @MainActor in
                    controller.pendingSeekTime = nil
                }
            }

            var pauseFlag: Int32 = controller.isPlaying ? 0 : 1
            mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &pauseFlag)

            var speed = controller.playbackRate
            mpv_set_property(mpv, "speed", MPV_FORMAT_DOUBLE, &speed)

            if lastSubtitleSize != settings.subtitleFontSize || lastSubtitleColor != settings.subtitleColor {
                applySubtitleStyle(mpv, settings: settings)
            }
            #endif
        }

        #if canImport(Libmpv)
        private func applySubtitleStyle(_ handle: OpaquePointer, settings: AppSettings) {
            lastSubtitleSize = settings.subtitleFontSize
            lastSubtitleColor = settings.subtitleColor
            setOption(handle, "sub-font-size", "\(Int(settings.subtitleFontSize * 2.2))")
            setOption(handle, "sub-color", settings.subtitleColor.mpvHex)
            setOption(handle, "sub-border-size", settings.subtitleOutlineEnabled ? "2.5" : "0")
        }

        private func load(url: URL, headers: [String: String]) {
            guard let mpv else { return }

            if let ua = headers["User-Agent"] {
                setPropertyString(mpv, "user-agent", ua)
            }
            if let referer = headers["Referer"] {
                setPropertyString(mpv, "referrer", referer)
            }

            // 使用 MPV_FORMAT_NODE_ARRAY 字符串数组注入多 HTTP Header，
            // 避免夸克 / UC Cookie 自带逗号 `,` 被 MPV 字符串切分导致 403
            let headerFields = headers
                .filter { $0.key != "User-Agent" && $0.key != "Referer" }
                .map { "\($0.key): \($0.value)" }
            setHeaderFieldsArray(mpv, headerFields)

            command(mpv, ["loadfile", url.absoluteString, "replace"])
        }

        private func setHeaderFieldsArray(_ handle: OpaquePointer, _ fields: [String]) {
            var cStrings = fields.map { strdup($0) }
            defer {
                for ptr in cStrings where ptr != nil { free(ptr) }
            }
            var nodes = cStrings.map { ptr -> mpv_node in
                var n = mpv_node()
                n.format = MPV_FORMAT_STRING
                n.u.string = ptr
                return n
            }
            nodes.withUnsafeMutableBufferPointer { buf in
                var list = mpv_node_list()
                list.num = Int32(buf.count)
                list.values = buf.baseAddress
                list.keys = nil
                withUnsafeMutablePointer(to: &list) { listPtr in
                    var root = mpv_node()
                    root.format = MPV_FORMAT_NODE_ARRAY
                    root.u.list = listPtr
                    _ = mpv_set_property(handle, "http-header-fields", MPV_FORMAT_NODE, &root)
                }
            }
        }

        private func startEventLoop() {
            eventQueue.async { [weak self] in
                while let self, !self.isDestroyed, let mpv = self.mpv {
                    guard let eventPtr = mpv_wait_event(mpv, 0.25) else { continue }
                    let event = eventPtr.pointee
                    switch event.event_id {
                    case MPV_EVENT_SHUTDOWN:
                        return
                    case MPV_EVENT_FILE_LOADED:
                        Task { @MainActor in
                            self.controller?.isBuffering = false
                        }
                    case MPV_EVENT_END_FILE:
                        if let endPtr = event.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                            let reason = endPtr.pointee.reason
                            if reason == MPV_END_FILE_REASON_ERROR {
                                Task { @MainActor in
                                    self.controller?.handlePlaybackFailed("MPV 播放出错，请检查网络或切换线路")
                                }
                            } else if reason == MPV_END_FILE_REASON_EOF {
                                Task { @MainActor in
                                    self.controller?.handlePlaybackFinished()
                                }
                            }
                        }
                    case MPV_EVENT_PROPERTY_CHANGE:
                        if let prop = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee,
                           let namePtr = prop.name {
                            let name = String(cString: namePtr)
                            if name == "time-pos", prop.format == MPV_FORMAT_DOUBLE, let data = prop.data {
                                let val = data.assumingMemoryBound(to: Double.self).pointee
                                Task { @MainActor in
                                    self.controller?.currentTime = val
                                }
                            } else if name == "duration", prop.format == MPV_FORMAT_DOUBLE, let data = prop.data {
                                let val = data.assumingMemoryBound(to: Double.self).pointee
                                Task { @MainActor in
                                    self.controller?.duration = val
                                }
                            } else if name == "paused-for-cache", prop.format == MPV_FORMAT_FLAG, let data = prop.data {
                                let val = data.assumingMemoryBound(to: Int32.self).pointee != 0
                                Task { @MainActor in
                                    self.controller?.isBuffering = val
                                }
                            }
                        }
                    default:
                        break
                    }
                }
            }
        }

        private func setOption(_ handle: OpaquePointer, _ name: String, _ value: String) {
            mpv_set_option_string(handle, name, value)
        }

        private func setPropertyString(_ handle: OpaquePointer, _ name: String, _ value: String) {
            mpv_set_property_string(handle, name, value)
        }

        private func command(_ handle: OpaquePointer, _ args: [String]) {
            var cArgs = args.map { strdup($0) }
            cArgs.append(nil)
            defer {
                for ptr in cArgs where ptr != nil { free(ptr) }
            }
            cArgs.withUnsafeMutableBufferPointer { buf in
                var constPtrs = buf.map { UnsafePointer<CChar>($0) }
                _ = constPtrs.withUnsafeMutableBufferPointer { ptrBuf in
                    mpv_command(handle, ptrBuf.baseAddress)
                }
            }
        }
        #endif

        func teardown() {
            isDestroyed = true
            #if canImport(Libmpv)
            if let mpv {
                mpv_terminate_destroy(mpv)
                self.mpv = nil
            }
            #endif
        }
    }
}
