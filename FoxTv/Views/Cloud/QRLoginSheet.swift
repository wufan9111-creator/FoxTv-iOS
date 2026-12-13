import SwiftUI
import CoreImage.CIFilterBuiltins

/// 网盘二维码扫码登录弹窗
struct QRLoginSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let drive: CloudDriveType

    @State private var session: CloudDriveQRLogin?
    @State private var qrImage: UIImage?
    @State private var statusText = "正在生成登录二维码..."
    @State private var isExpired = false
    @State private var pollTask: Task<Void, Never>?

    private let context = CIContext()
    private let filter = CIFilter.qrCodeGenerator()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("请使用「\(drive.displayName)」手机 App 扫码登录")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.white)
                        .frame(width: 230, height: 230)

                    if let qrImage {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 200, height: 200)
                    } else {
                        ProgressView()
                            .tint(.black)
                    }
                }

                Text(statusText)
                    .font(.subheadline)
                    .foregroundColor(isExpired ? .orange : .secondary)

                if isExpired {
                    Button("刷新二维码") {
                        startLogin()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Text("登录凭证仅保存在本机 Keychain，不上传任何服务器。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .padding(.top, 8)
            }
            .padding(24)
            .navigationTitle("\(drive.displayName)扫码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                startLogin()
            }
            .onDisappear {
                pollTask?.cancel()
            }
        }
    }

    private func startLogin() {
        pollTask?.cancel()
        qrImage = nil
        isExpired = false
        statusText = "正在请求二维码..."

        pollTask = Task {
            do {
                let qr = try await CloudDriveQRLogin.start(drive)
                self.session = qr
                self.qrImage = makeQRCode(from: qr.qrContent)
                self.statusText = "等待扫码确认..."

                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let status = try await qr.poll()
                    switch status {
                    case .waiting:
                        continue
                    case .expired:
                        self.isExpired = true
                        self.statusText = "二维码已过期，请点击刷新"
                        return
                    case .signedIn(let creds):
                        let account = CloudAccount(
                            drive: drive,
                            nickname: drive.displayName,
                            cookie: creds.cookie,
                            serviceTicket: creds.serviceTicket,
                            refreshToken: creds.refreshToken,
                            accessToken: creds.accessToken,
                            updatedAt: Date()
                        )
                        CloudDriveService.shared.saveAccount(account)
                        appState.refreshCloudAccounts()
                        self.statusText = "登录成功！"
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        dismiss()
                        return
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.isExpired = true
                    self.statusText = "登录失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func makeQRCode(from string: String) -> UIImage? {
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
