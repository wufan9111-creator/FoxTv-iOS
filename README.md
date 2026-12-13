# Fox影视 iOS 版（FoxTv）

基于 SwiftUI 原生打造的 iOS 影视播放器，功能对标安卓端 Fox影视（FongMi / TVBox 系），纯净无广告、零追踪、零使用成本。

## 核心特性
- **清爽双 Tab 极简交互**：底部仅保留「首页 / 我的」，左上角 Logo 一键切换所有实测可用站源，首页直接展示该站点的真实分类与片单。
- **开箱即用纯净站源**：内置经双轨安卓 UA 实测连通且通过 M3U8 纯净度抽检（0 广告切片/低断层）的影视与网盘 4K 站源，同时支持导入外部 TVBox 订阅（饭太硬图片伪装 Base64 JSON、宽松 JSON、drpy2 JS 源）自动合并去重。
- **双轨 UA 全链路注入**：配置拉取默认 `okhttp/3.12.13`；站点、爬虫、海报图（`CachedAsyncImage` 防盗链加载）、网盘与播放器取流全链路默认伪装安卓 WebView UA + Referer，支持设置修改与站点级 `header/ua` 覆盖。
- **三内核播放器无缝切换**：系统 `AVPlayer`（省电、画中画、AirPlay）+ `MPVKit-GPL`（4K/HDR/杜比视界/AV1 硬解 + 内嵌思源黑体 ASS 字幕）+ `MobileVLCKit`（全格式高兼容）。
- **M3U8 智能去广告与网盘 4K**：内置本地 HTTP 代理服务（支持后台音频保活），自动过滤 M3U8 插播广告分片，并支持夸克 / 阿里云盘 / UC 网盘扫码登录（Token 仅存本机 Keychain）播放 4K 原画。
- **云端构建未签名 IPA**：通过 GitHub Actions macOS Runner 一键产出 `FoxTv-iOS-unsigned.ipa`，自行签名侧载即可安装。

## 开源协议
本项目遵循 [GPL-3.0](LICENSE) 协议开源，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
