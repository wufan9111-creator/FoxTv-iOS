import SwiftUI

/// TVBox 配置订阅导入弹窗（一键支持饭太硬图片伪装配置与自定义配置地址）
struct ConfigImportSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var inputURL: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("输入 TVBox 配置订阅地址") {
                    TextField("http://www.饭太硬.cc/tv", text: $inputURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button {
                        inputURL = AppSettings.defaultFTYConfigURL
                    } label: {
                        Label("一键填入饭太硬主配置", systemImage: "sparkles")
                    }
                }

                Section {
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
                                Text("正在拉取并解码配置...")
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

                Section("支持格式说明") {
                    Text("• 自动使用配置轨道 UA（默认 okhttp/3.12.13）拉取\n• 自动解码饭太硬图片伪装 Base64 JSON 与宽松注释 JSON\n• 自动筛选 iOS 可运行的 CMS / drpy2 JS 源并与内置纯净源合并")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("导入配置订阅")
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
