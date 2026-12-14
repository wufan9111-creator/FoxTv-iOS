# Fox影视 iOS 版（FoxTv）—— 项目记忆（最高优先级，务必遵守）

## 0. 项目主方向与架构主线（不可跑偏）
- **当前唯一主方向：开发 Fox影视 iOS 原生 App（产品与代码命名：`FoxTv`，显示名：`Fox影视`，Logo：`D:\Antigravity\Frong Mi+Seal整合\logo_transparent.png`）**。
- **正式确立的核心架构主线（纯 CatPawOpen 猫源单核心）**：
  > **以 CatPawOpen 猫源（唐三主源一及备用一/备用二）为唯一影视 / 秒播 / 4K 网盘 / 虎牙斗鱼 / 体育 / 音乐核心数据引擎 + FoxTv 原生三内核（MPV / VLC / AVPlayer）4K/HDR 播放器与清爽 SwiftUI 界面 + 内置 5 路 M3U 电视直播**。
- **纯云端构建**：通过 GitHub Actions macOS（XcodeGen + SPM）自动下载并嵌入 `NodeMobile.xcframework`（`jo32/nodejs-mobile`）与开源中文字体 `NotoSansSC-Regular.ttf`，产出**未签名 IPA**，用户自行签名侧载。
- **网页版（`D:\Antigravity\FoxTV-Web\`）暂停**：**在用户明确说“需要完善网页端”之前，不得修改网页版，也不得在回复中提醒、建议或询问网页端事项。**
- **零使用成本、无任何广告 SDK、无追踪（不申请 IDFA）、遵守 GPL-3.0 开源协议。**

## 1. 明确边界与已放弃事项（避免架构重叠/走回头路）
1. **已正式放弃饭太硬点播配置与 drpy2 JS 源**：猫源（主源一）实测已自带完整可用的 95 个站点（涵盖秒播影视、4K 网盘、虎牙直播、斗鱼直播、瓜子体育、音乐、豆瓣首页等），不再维护在 JavaScriptCore 下不稳定的 drpy2 与饭太硬点播配置；若用户本地缓存遗留旧的饭太硬地址，启动自动回退至「主源一」。
2. **不再重复开发自研第二套网盘扫码 / 目录浏览 / 转存直链 / HTML 盘搜**：网盘 4K 账号登录统一走 CatPawOpen 内嵌网页配置中心（夸克 / UC / 百度 / 115 / 123 云盘），并提供「一键清除所有网盘账号与登录状态」（同步清空 `WKWebsiteDataStore` Cookie/存储、猫源本地 `Profiles` 与遗留 Keychain）。
3. **不内置公共采集站与短剧模块**：站点列表保持干净纯粹，底部导航栏仅保留 **「首页」「我的」** 双 Tab；内置 5 路实测可用 M3U 电视直播与 `hosts` 映射放在「我的 → 电视直播」。
4. **彻底隐藏手动配置订阅入口（不留开发者模式）**：所有主力猫源均内置在代码中，用户统一通过点击首页左上角 Logo 弹出的一体化极速切源面板，一键切换「主源一」「主源一（备用一）」「主源一（备用二）」及当前站点。
5. **不绕过 CAPTCHA 或人机验证**；不引入需商业授权的播放器 SDK。

## 2. 已落地的核心能力清单
1. **CatPawOpen（猫源）iOS 原生运行时**
   - 内嵌预编译 `NodeMobile.xcframework` + `NodeHost` 脚本，支持 `index.js.md5` / `index.js`（HTTP Basic Auth + 302 跳转 + MD5 缓存键）、`/config` 站点提取与 `/spider/<key>/<type>` 调度（含已修正的 `play` 路由参数与实时 `catWebsite` 端口回传）；
   - 内置唐三 3 个 iOS 专用主力猫源：**主源一**（默认首选）、**主源一（备用一）**、**主源一（备用二）**；
   - 完整解析多画质数组，按「原画 > 4K/2160P/HDR > 蓝光/1080P > 720P > 其他」自动优选，播放页支持手动切画质并从当前进度续播；
   - 打通 3 个内嵌配置中心入口：切源面板点「配置|中心」直弹、站点/详情/播放报错含“配置中心/Cookie”时附带快捷按钮、「我的 → 网盘 4K 管理」入口（均直接获取 Node 实时端口拼接 `/website`）。
2. **默认首页、秒播优先排序与流式聚合搜索**
   - 默认优先选中 **「豆瓣|首页」**，自动过滤日期/广告公告占位站；切源面板稳定按 `豆瓣|首页 → 配置|中心 → 秒播/直链影视站 → 网盘 4K 站` 排序；
   - 点击豆瓣影片或首页毛玻璃卡片式轮播图时，直接带片名跳转 `SearchView` 触发全站并发流式聚合搜索；
   - `SiteEngine.aggregateSearchStream` 流式返回结果（先到先渲染），单站 8 秒独立超时自动取消，自动过滤低于 1080P 的低画质结果（保留未标清晰度的秒播源），排序强制「秒播影视站在前、网盘资源在后」。
3. **三内核 4K / HDR 播放器与去重网络层**
   - 支持 **MPV（`MPVKit-GPL`：libmpv + FFmpeg + libass + libplacebo + libdovi + dav1d + 内嵌思源黑体） / VLC（`MobileVLCKit`） / AVPlayer** 三内核自由切换；
   - 自动模式下检测到 `.mkv` / 网盘原画 / 猫源代理流优先选用 MPV，单内核失败且无更多线路时按 `MPV → VLC → AVPlayer` 自动兜底降级；
   - MPV 使用 `MPV_FORMAT_NODE_ARRAY` 注入多 HTTP Header（避免夸克/UC Cookie 逗号被截断报 403），`MPVMetalContainerView.layoutSubviews()` 实时同步 `drawableSize` 与 `contentsScale` 防旋转黑屏/错位；
   - 尊重猫源 `play` 返回的 UA / Referer / Cookie，不强行覆盖；猫源自带 `127.0.0.1` 代理地址及 MPV/VLC 大文件流绝不套二次代理；`LocalProxyServer` 仅 M3U8 去广告走内存，大文件流改用 `URLSession.bytes(for:)` 64KB 流式分块转发根治 OOM；
   - 具备真实加载超时定时器（按设置秒数触发换线/报错）、手动横竖屏切换、锁屏防误触、AirPlay、倍速、跳过片头、观看历史续播/删除/清空、字幕字号/颜色调节。
4. **电视直播与双轨 UA**
   - 内置 5 路实测可用 M3U 电视直播与 `hosts` 域名映射（失败自动回退直连原域名），入口位于「我的 → 电视直播」；
   - 配置拉取默认 `okhttp/3.12.13`，站点/媒体/海报图（`CachedAsyncImage`）默认安卓 WebView UA + Referer，且尊重猫源/站点覆盖。

## 3. 环境与路径规则
- 所有代码、依赖、缓存、构建产物统一放在 `D:\Antigravity\` 下（本项目：`D:\Antigravity\FoxTV-iOS\`；缓存：`D:\Antigravity\cache\`），**严禁占用 C 盘**。
- 全程简体中文沟通与注释。

## 4. 后续迭代重点（全部聚焦播放体验与原生打磨）
- **视频播放端优化**：起播速度、FLV / M3U8 / 4K HDR 稳定性、续播精准度、多画质切换与解码兼容性；
- **原生 iOS UI 与交互打磨**：流畅度、手势控制、横竖屏切换与视觉一致性。
