# Fox影视 iOS 版（FoxTv）

基于 SwiftUI 原生打造的 iOS 影视播放器，功能对标安卓端 Fox影视（FongMi / TVBox 系），纯净无广告、零追踪、零使用成本。

## 核心特性
- **双轨 UA 策略**：配置拉取默认 `okhttp/3.12.13`（完美解码饭太硬图片伪装 Base64 JSON 配置）；站点/爬虫/播放器默认伪装安卓 WebView UA，支持设置修改与站点级 `header/ua` 覆盖。
- **多源与直播**：支持 `type 0/1` 苹果 CMS 源、`type 3` drpy2 JS 源（内置 JavaScriptCore 运行时，支持热更新）、`hosts` 域名映射以及 M3U/TXT 电视直播源。
- **多源并发聚合搜索**：并发搜索、合并去重、支持按清晰度优先或响应速度优先排序。
- **多播放器无缝切换**：系统 `AVPlayer`（省电、画中画、AirPlay）+ `MPVKit-GPL`（`libmpv` + `FFmpeg` + `libass` + `libplacebo` + `libdovi` + `dav1d`，支持 4K/HDR/杜比视界/AV1 硬解），并在构建时自动内嵌开源思源黑体 `NotoSansSC` 避免中文与 ASS 字幕乱码。
- **M3U8 智能去广告与网盘 4K**：内置本地 HTTP 代理服务（支持后台音频保活），自动过滤 M3U8 插播广告分片，并支持夸克 / 阿里云盘 / UC 网盘扫码登录（Token 仅存本机 Keychain）播放 4K 原画。
- **云端构建未签名 IPA**：通过 GitHub Actions macOS Runner 一键产出 `FoxTv-iOS-unsigned.ipa`，自行签名侧载即可安装。

## 开源协议
本项目遵循 [GPL-3.0](LICENSE) 协议开源，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
