# Fox影视 iOS 版（FoxTv）—— 项目记忆（最高优先级，务必遵守）

## 0. 项目主方向与架构主线（不可跑偏）
- **当前唯一主方向：开发 Fox影视 iOS 原生 App（产品与代码命名：`FoxTv`，显示名：`Fox影视`，Logo：`D:\Antigravity\Frong Mi+Seal整合\logo_transparent.png`）**。
- **正式确立的核心架构主线（猫抓单主线）**：
  > **以 CatPawOpen 猫源为核心影视与网盘 4K 数据引擎 + FoxTv 原生三内核（MPV / VLC / AVPlayer）4K/HDR 播放器与清爽 SwiftUI 界面 + 轻量保留饭太硬 P0（5 路直播、hosts、虎牙/斗鱼 drpy2）**。
- **纯云端构建**：通过 GitHub Actions macOS（XcodeGen + SPM）自动下载并嵌入 `NodeMobile.xcframework`（`jo32/nodejs-mobile`）与开源中文字体 `NotoSansSC-Regular.ttf`，产出**未签名 IPA**，用户自行签名侧载。
- **网页版（`D:\Antigravity\FoxTV-Web\`）暂停**：**在用户明确说“需要完善网页端”之前，不得修改网页版，也不得在回复中提醒、建议或询问网页端事项。**
- **零使用成本、无任何广告 SDK、无追踪（不申请 IDFA）、遵守 GPL-3.0 开源协议。**

## 1. 明确边界与不做事项（避免架构重叠/打架）
1. **不再重复开发自研第二套网盘扫码 / 目录浏览 / 转存直链 / HTML 盘搜**：网盘 4K 账号登录统一走 CatPawOpen 内嵌网页配置中心（夸克 / UC / 百度 / 115 / 123 云盘），并提供「一键清除所有网盘账号与登录状态」（同步清空 `WKWebsiteDataStore` Cookie/存储、猫源本地 `Profiles` 与遗留 Keychain）。
2. **不内置公共采集站（红牛/光速/速播/百度/量子等）与短剧模块**：站点列表保持干净纯粹，底部导航栏仅保留 **「首页」「我的」** 双 Tab；电视直播入口放在「我的 → 电视直播」。
3. **彻底隐藏手动配置订阅入口（不留开发者模式）**：所有主力源均内置在代码中，用户统一通过点击首页左上角 Logo 弹出的一体化极速切源面板，一键切换内置订阅（唐三主用源二（一）/（二）/（三）、饭太硬主配置）与当前站点。
4. **不绕过 CAPTCHA 或人机验证**；不引入需商业授权的播放器 SDK。

## 2. 已落地的核心能力清单
1. **CatPawOpen（猫源）iOS 原生运行时**
   - 内嵌预编译 `NodeMobile.xcframework` + `NodeHost` 脚本，支持 `index.js.md5` / `index.js`（HTTP Basic Auth + 302 跳转 + MD5 缓存键）、`/config` 站点提取与 `/spider/<key>/<type>` 调度；
   - 内置唐三 3 个 iOS 专用主力源：**主用源二（一）**（默认首选）、**主用源二（二）**、**主用源二（三）**；
   - 完整解析多画质数组，按「原画 > 4K/2160P/HDR > 蓝光/1080P > 720P > 其他」自动优选，播放页支持手动切画质并从当前进度续播；
   - 打通 3 个内嵌配置中心入口：切源面板点「配置|中心」直弹、站点/详情/播放报错含“配置中心/Cookie”时附带快捷按钮、「我的 → 网盘 4K 管理」入口。
2. **默认首页与流式聚合搜索**
   - 默认优先选中 **「豆瓣|首页」**，自动过滤日期/广告公告占位站；点击豆瓣影片或首页毛玻璃卡片式轮播图时，直接带片名跳转 `SearchView` 触发全站并发流式聚合搜索；
   - `SiteEngine.aggregateSearchStream` 流式返回结果（先到先渲染），单站 8 秒独立超时自动取消，严格过滤豆瓣、配置中心、我的网盘、公告占位项。
3. **三内核 4K / HDR 播放器与去重网络层**
   - 支持 **MPV（`MPVKit-GPL`：libmpv + FFmpeg + libass + libplacebo + libdovi + dav1d + 内嵌思源黑体） / VLC（`MobileVLCKit`） / AVPlayer** 三内核自由切换；
   - 自动模式下检测到 `.mkv` / 网盘原画 / 猫源代理流优先选用 MPV，单内核失败且无更多线路时按 `MPV → VLC → AVPlayer` 自动兜底降级；
   - MPV 使用 `MPV_FORMAT_NODE_ARRAY` 注入多 HTTP Header（避免夸克/UC Cookie 逗号被截断报 403），`MPVMetalContainerView.layoutSubviews()` 实时同步 `drawableSize` 与 `contentsScale` 防旋转黑屏/错位；
   - 尊重猫源 `play` 返回的 UA / Referer / Cookie，不强行覆盖；猫源自带 `127.0.0.1` 代理地址及 MPV/VLC 大文件流绝不套二次代理；`LocalProxyServer` 仅 M3U8 去广告走内存，大文件流改用 `URLSession.bytes(for:)` 64KB 流式分块转发根治 OOM；
   - 具备真实加载超时定时器（按设置秒数触发换线/报错）、手动横竖屏切换、锁屏防误触、AirPlay、倍速、跳过片头、观看历史续播/删除/清空、字幕字号/颜色调节。
4. **双轨 UA 与饭太硬 P0 保留能力**
   - 配置拉取轨道默认 `okhttp/3.12.13`（饭太硬使用标准 Punycode `http://www.xn--sss604efuw.cc/tv`，加固 Base64 多位置遍历 + 校验解析）；站点/媒体/海报图（`CachedAsyncImage`）默认安卓 WebView UA + Referer，且尊重站点/猫源覆盖；
   - 轻量保留饭太硬 5 路直播源、`hosts` 域名映射（失败自动回退直连原域名）与虎牙/斗鱼 drpy2 JS 源。

## 3. 环境与路径规则
- 所有代码、依赖、缓存、构建产物统一放在 `D:\Antigravity\` 下（本项目：`D:\Antigravity\FoxTV-iOS\`；缓存：`D:\Antigravity\cache\`），**严禁占用 C 盘**。
- 全程简体中文沟通与注释。

## 4. 后续迭代重点
- 统一聚焦：**播放成功率、4K 原画清晰度与流畅度体验、以及原生 iOS 界面与播放交互打磨**。
