import SwiftUI
import AVKit
import UIKit

/// 统一全屏播放器界面：AVPlayer / MPV / VLC 三内核切换、画质切换、横竖屏切换、锁屏防误触、AirPlay、选集/换线、字幕与配置中心快捷入口
struct UnifiedPlayerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller: PlayerController

    @State private var showControls = true
    @State private var isScreenLocked = false
    @State private var isLandscape = false
    @State private var showEpisodesSheet = false
    @State private var showSubtitleSheet = false
    @State private var configCenterTarget: IdentifiableURL?
    @State private var isDraggingSlider = false
    @State private var dragSliderValue: Double = 0

    private let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    init(request: PlaybackRequest, appState: AppState) {
        _controller = StateObject(wrappedValue: PlayerController(request: request, appState: appState))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 视频渲染层（AVPlayer / MPV / VLC 三内核）
            Group {
                switch controller.activeKernel {
                case .mpv:
                    MPVPlayerSurfaceView(controller: controller, settings: appState.settings)
                case .vlc:
                    VLCPlayerSurfaceView(controller: controller, settings: appState.settings)
                case .avplayer:
                    AVPlayerSurfaceView(controller: controller)
                }
            }
            .ignoresSafeArea()
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showControls.toggle()
                }
            }

            // 顶部状态提示横幅
            if let banner = controller.statusBanner {
                VStack {
                    Text(banner)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }

            // 错误状态 / 缓冲中
            if let error = controller.errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)

                    HStack(spacing: 10) {
                        Button("重试") {
                            controller.startCurrentEpisode()
                        }
                        .buttonStyle(.borderedProminent)

                        if error.contains("配置中心") || error.localizedCaseInsensitiveContains("cookie") {
                            Button("打开配置中心登录") {
                                Task { await openConfigCenter(hint: error) }
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                        }

                        Menu("切换内核") {
                            ForEach(ActivePlayerKernel.allCases) { kernel in
                                Button {
                                    controller.switchKernel(to: kernel)
                                } label: {
                                    if kernel == controller.activeKernel {
                                        Label(kernel.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(kernel.rawValue)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                }
                .padding(24)
                .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
            } else if controller.isBuffering {
                ProgressView("缓冲中...")
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .foregroundColor(.white)
                    .padding(18)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }

            // 底部精简进度条（隐藏控制栏时显示）
            if (!showControls || isScreenLocked) && appState.settings.showBottomProgress && controller.duration > 0 && !controller.request.isLive {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.2))
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(width: geo.size.width * min(1, max(0, controller.currentTime / controller.duration)))
                        }
                    }
                    .frame(height: 2.5)
                }
                .ignoresSafeArea(edges: .bottom)
            }

            // 锁屏防误触模式：仅显示左侧解锁图标
            if isScreenLocked {
                if showControls {
                    HStack {
                        Button {
                            withAnimation {
                                isScreenLocked = false
                                showControls = true
                            }
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.title3)
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.black.opacity(0.6), in: Circle())
                        }
                        .padding(.leading, 20)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            } else if showControls {
                controlsOverlay
                    .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            controller.startCurrentEpisode()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            controller.saveProgress()
            if isLandscape {
                requestOrientation(landscape: false)
            }
        }
        .sheet(isPresented: $showEpisodesSheet) {
            episodesSheet
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSubtitleSheet) {
            subtitleQuickSheet
                .presentationDetents([.fraction(0.42)])
        }
        .sheet(item: $configCenterTarget) { target in
            InAppWebViewSheet(url: target.url, title: "猫源配置中心")
        }
    }

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            // 顶部栏
            HStack(spacing: 10) {
                Button {
                    controller.saveProgress()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.4), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.request.title)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if let ep = controller.currentEpisode, let route = controller.currentRoute {
                        Text("\(route.name) · \(ep.name)")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }

                Spacer()

                // 锁屏防误触按钮
                Button {
                    withAnimation {
                        isScreenLocked = true
                        showControls = false
                    }
                } label: {
                    Image(systemName: "lock.open")
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.4), in: Circle())
                }

                // 手动横竖屏切换按钮
                Button {
                    isLandscape.toggle()
                    requestOrientation(landscape: isLandscape)
                } label: {
                    Image(systemName: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.4), in: Circle())
                }

                // 三内核切换菜单（AVPlayer / MPV / VLC）
                Menu {
                    ForEach(ActivePlayerKernel.allCases) { kernel in
                        Button {
                            controller.switchKernel(to: kernel)
                        } label: {
                            if kernel == controller.activeKernel {
                                Label(kernel.rawValue, systemImage: "checkmark")
                            } else {
                                Text(kernel.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(controller.activeKernel.rawValue)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.85), in: Capsule())
                }

                // AirPlay 投屏按钮
                AirPlayPickerButton()
                    .frame(width: 32, height: 32)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .background(
                LinearGradient(colors: [Color.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
            )

            Spacer()

            // 底部控制栏
            VStack(spacing: 10) {
                if !controller.request.isLive {
                    HStack(spacing: 10) {
                        Text(formatTime(isDraggingSlider ? dragSliderValue : controller.currentTime))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.white)

                        Slider(
                            value: Binding(
                                get: { isDraggingSlider ? dragSliderValue : controller.currentTime },
                                set: { dragSliderValue = $0 }
                            ),
                            in: 0...max(1, controller.duration),
                            onEditingChanged: { editing in
                                isDraggingSlider = editing
                                if !editing {
                                    controller.seek(to: dragSliderValue)
                                }
                            }
                        )
                        .tint(.accentColor)

                        Text(formatTime(controller.duration))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.white.opacity(0.8))
                    }
                }

                HStack(spacing: 14) {
                    Button {
                        controller.isPlaying.toggle()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }

                    if !controller.request.isLive {
                        Button {
                            controller.seek(to: max(0, controller.currentTime - 15))
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.title3)
                                .foregroundColor(.white)
                        }

                        Button {
                            controller.seek(to: controller.currentTime + 15)
                        } label: {
                            Image(systemName: "goforward.15")
                                .font(.title3)
                                .foregroundColor(.white)
                        }
                    }

                    Spacer()

                    // 画质切换菜单（支持猫源多清晰度实时切换并续播）
                    if controller.qualityOptions.count > 1 {
                        Menu {
                            ForEach(Array(controller.qualityOptions.enumerated()), id: \.offset) { idx, option in
                                Button {
                                    controller.switchQuality(to: idx)
                                } label: {
                                    if idx == controller.selectedQualityIndex {
                                        Label(option.label, systemImage: "checkmark")
                                    } else {
                                        Text(option.label)
                                    }
                                }
                            }
                        } label: {
                            Text(controller.currentQualityLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.orange.opacity(0.85), in: Capsule())
                        }
                    }

                    // 倍速切换
                    if !controller.request.isLive {
                        Menu {
                            ForEach(speedOptions, id: \.self) { rate in
                                Button("\(String(format: "%g", rate))x") {
                                    controller.playbackRate = rate
                                }
                            }
                        } label: {
                            Text("\(String(format: "%g", controller.playbackRate))x")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.18), in: Capsule())
                        }
                    }

                    // 字幕设置
                    Button {
                        showSubtitleSheet = true
                    } label: {
                        Label("字幕", systemImage: "captions.bubble")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white)
                    }

                    // 选集 / 换线
                    if !controller.request.routes.isEmpty {
                        Button {
                            showEpisodesSheet = true
                        } label: {
                            Label("选集", systemImage: "list.bullet")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
            .padding(.top, 14)
            .background(
                LinearGradient(colors: [.clear, Color.black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
            )
        }
    }

    private func requestOrientation(landscape: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let orientations: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
    }

    private func openConfigCenter(hint: String) async {
        let configSite = appState.config.sites.first(where: { $0.isConfigCenterSite })
            ?? appState.config.sites.first(where: { $0.capability == .catPawOpen })
        if let url = await CatPawOpenRuntime.shared.resolveConfigCenterURL(for: configSite, hintText: hint) {
            configCenterTarget = IdentifiableURL(url: url)
        }
    }

    private var episodesSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(controller.request.routes.enumerated()), id: \.offset) { idx, route in
                            Button(route.name) {
                                controller.currentRouteIndex = idx
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                idx == controller.currentRouteIndex ? Color.accentColor : Color.secondary.opacity(0.2),
                                in: Capsule()
                            )
                            .foregroundColor(.white)
                        }
                    }
                    .padding(.horizontal)
                }

                if let route = controller.currentRoute {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                            ForEach(Array(route.episodes.enumerated()), id: \.offset) { epIdx, ep in
                                Button {
                                    controller.selectEpisode(routeIndex: controller.currentRouteIndex, episodeIndex: epIdx)
                                    showEpisodesSheet = false
                                } label: {
                                    Text(ep.name)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            epIdx == controller.currentEpisodeIndex ? Color.accentColor : Color.secondary.opacity(0.18),
                                            in: RoundedRectangle(cornerRadius: 8)
                                        )
                                        .foregroundColor(.white)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.top, 12)
            .navigationTitle("选集与线路")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var subtitleQuickSheet: some View {
        NavigationStack {
            Form {
                Section("字幕样式（实时生效于 MPV / libass）") {
                    HStack {
                        Text("字号：\(Int(appState.settings.subtitleFontSize)) 号")
                        Slider(value: $appState.settings.subtitleFontSize, in: 14...34, step: 1) { _ in
                            appState.saveSettings()
                        }
                    }

                    Picker("字幕颜色", selection: $appState.settings.subtitleColor) {
                        ForEach(SubtitleColorPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    .onChange(of: appState.settings.subtitleColor) { _ in
                        appState.saveSettings()
                    }

                    Toggle("文字描边", isOn: $appState.settings.subtitleOutlineEnabled)
                        .onChange(of: appState.settings.subtitleOutlineEnabled) { _ in
                            appState.saveSettings()
                        }
                }
            }
            .navigationTitle("字幕设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

struct AirPlayPickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.activeTintColor = UIColor.systemOrange
        picker.tintColor = UIColor.white
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
