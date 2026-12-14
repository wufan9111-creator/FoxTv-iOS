import SwiftUI

/// 冷启动小狐狸开屏动画（总时长 ~0.9 秒，支持轻点跳过）
/// 动画节奏：弹性轻跃入场 → 俏皮「眨眼/轻点头」微动效 + 柔和流光掠过 → 轻浮平滑淡出
struct SplashOverlayView: View {
    let onFinish: () -> Void

    @State private var logoScaleX: CGFloat = 0.72
    @State private var logoScaleY: CGFloat = 0.72
    @State private var logoOffsetY: CGFloat = 18
    @State private var logoRotation: Double = 0
    @State private var contentOpacity: Double = 0
    @State private var shimmerOffset: CGFloat = -110
    @State private var overlayOpacity: Double = 1
    @State private var overlayScale: CGFloat = 1.0
    @State private var finished = false

    var body: some View {
        ZStack {
            Color("LaunchBackground")
                .ignoresSafeArea()

            VStack(spacing: 14) {
                ZStack {
                    Image("FoxLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 96, height: 96)

                    // 柔和流光斜掠过小狐狸
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.45), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: 44, height: 120)
                    .rotationEffect(.degrees(22))
                    .offset(x: shimmerOffset)
                    .mask(
                        Image("FoxLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 96, height: 96)
                    )
                }
                .scaleEffect(x: logoScaleX, y: logoScaleY, anchor: .bottom)
                .rotationEffect(.degrees(logoRotation))
                .offset(y: logoOffsetY)

                Text("Fox影视")
                    .font(.title3.weight(.bold))
                    .tracking(1.2)
                    .foregroundColor(.white.opacity(0.92))
                    .offset(y: logoOffsetY * 0.4)
            }
            .opacity(contentOpacity)
            .scaleEffect(overlayScale)
        }
        .opacity(overlayOpacity)
        .contentShape(Rectangle())
        .onTapGesture {
            dismissQuickly()
        }
        .task {
            await playAnimationSequence()
        }
    }

    @MainActor
    private func playAnimationSequence() async {
        // 1. 弹性轻跃入场 (0.00s -> 0.28s)
        withAnimation(.spring(response: 0.30, dampingFraction: 0.68)) {
            logoScaleX = 1.0
            logoScaleY = 1.0
            logoOffsetY = 0
            contentOpacity = 1.0
        }

        try? await Task.sleep(nanoseconds: 280_000_000)
        guard !finished else { return }

        // 2. 俏皮「眨眼/轻点头」微动效 + 流光掠过 (0.28s -> 0.58s)
        withAnimation(.easeInOut(duration: 0.12)) {
            logoScaleX = 1.05
            logoScaleY = 0.87
            logoRotation = -5.5
        }
        withAnimation(.easeInOut(duration: 0.32)) {
            shimmerOffset = 115
        }

        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !finished else { return }

        withAnimation(.spring(response: 0.24, dampingFraction: 0.58)) {
            logoScaleX = 0.98
            logoScaleY = 1.04
            logoRotation = 3.0
        }

        try? await Task.sleep(nanoseconds: 130_000_000)
        guard !finished else { return }

        withAnimation(.spring(response: 0.20, dampingFraction: 0.72)) {
            logoScaleX = 1.0
            logoScaleY = 1.0
            logoRotation = 0
        }

        try? await Task.sleep(nanoseconds: 110_000_000)
        guard !finished else { return }

        // 3. 整体轻浮并平滑淡出 (0.64s -> 0.90s)
        withAnimation(.easeOut(duration: 0.26)) {
            overlayScale = 1.06
            logoOffsetY = -8
            overlayOpacity = 0
        }

        try? await Task.sleep(nanoseconds: 270_000_000)
        completeIfNeeded()
    }

    @MainActor
    private func dismissQuickly() {
        guard !finished else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            overlayOpacity = 0
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            completeIfNeeded()
        }
    }

    @MainActor
    private func completeIfNeeded() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}
