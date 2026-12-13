import SwiftUI

/// 配置订阅导入与预设切换弹窗（内置唐三 3 个 iOS 专用 CatPawOpen 接口与饭太硬主配置）
struct ConfigImportSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var inputURL: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("内置推荐订阅（一键切换）") {
                    ForEach(BuiltInSources.presetSubscriptions) { preset in
                        Button {
                            inputURL = preset.url
                            Task {
                                await appState.importConfig(from: preset.url)
                                if appState.configError == nil {
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                    Text(preset.subtitle)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if appState.configURL == preset.url {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                        .disabled(appState.isLoadingConfig)
                    }
                }

                Section("自定义订阅地址（TVBox / CatPawOpen 猫源）") {
                    TextField("输入 JSON 或 index.js.md5 地址", text: $inputURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button {
                        Task {
                            await appState.importConfig(from: inputURL)
                            if appState.configError == nil {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if appState.isLoadingConfig {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("正在拉取并初始化订阅...")
                            } else {
                                Text("确定导入")
                                    .bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isLoadingConfig)
                }

                if let error = appState.configError {
                    Section("错误信息") {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                Section("运行时状态") {
                    HStack {
                        Text("CatPawOpen (NodeMobile) 引擎")
                        Spacer()
                        Text(CatPawOpenRuntime.isAvailable ? "已就绪" : "需云端打包嵌入")
                            .font(.caption)
                            .foregroundColor(CatPawOpenRuntime.isAvailable ? .green : .orange)
                    }
                    Text("• 自动支持 CatPawOpen index.js.md5（HTTP Basic Auth + 302 跳转 + MD5 缓存）\n• 自动支持饭太硬图片伪装 Base64 JSON、hosts 域名映射与 5 路直播源")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("订阅配置与猫源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                inputURL = appState.configURL
            }
        }
    }
}
