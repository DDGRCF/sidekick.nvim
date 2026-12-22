# sidekick 远程同步 — Android 技术栈

> 总纲：`remote-sync-design.md`（先读它）。本文档只管 `app/android` 仓库
> （`github.com/DDGRCF/sidekick.android`，sidekick.nvim 的 submodule）内的实现。
> 协议以 `../server/proto/sidekick/v1/remote.proto` 为权威，本文档不写协议语义。

## 2026-12-22　投屏与应用切换

切到后台时立即取消投屏，停止请求最多等 2 秒，同时在本机关闭接收端。WebRTC 连接创建、能力查询与渲染器释放在后台线程执行，SurfaceView 初始化保留在主线程。返回投屏页时仅在 RESUMED 且窗口聚焦后等待 300 毫秒，并等待上一轮任务结束，再次核对焦点和生命周期后才消费恢复机会。连接中未取得可恢复授权的预览不会自动重开。

## 2026-12-22　投屏 v5

两端同步更新。手机在生成应答后立即开始交换网络候选，首帧、候选和连接失败可唤醒接收循环。插件可用时优先选择声明支持低延迟的 H.264 硬解，并保留软件回退。实际工作模式由 WebRTC 和驱动决定。仅已出画面的预览可缓存一套空闲 EGL 根上下文和 PeerConnectionFactory，20 秒后或收到内存压力通知时释放。每次关闭仍销毁连接、渲染器和数据通道，不保留图像或输入。

## 2026-12-22　投屏锁屏提示和重连

手机切到后台立即取消接收并尝试停止电脑端采集。只有已经播放且电脑记住授权时才保留 20 秒返回机会，仅限同一页面。主动退出、切换会话、进程退出均丢弃该状态。恢复保留键鼠模式、鼠标暂停状态和仍可用的屏幕序号，不重放键鼠输入或剪贴板。

网络中断、超时或连接租约失效时，已播放且有授权的预览最多每 30 秒自动恢复一次。启动阶段仅在电脑忙或中继暂时不可达时退避，最多等待 15 秒。锁屏、拒绝、无授权和密钥错误不自动重试。需要新版 Bridge 支持恢复操作，系统仍可要求确认。

投屏失败后可按原模式重新连接。仅查看使用单独的授权，电脑锁屏时需要先解锁。

## 2026-12-21　Linux 屏幕预览

点击投屏一次请求画面、键鼠与可选的剪贴板写入权限，首次由电脑确认。系统允许时恢复组合授权，失败可使用仅查看模式。鼠标图标高亮表示控制已开启。单指移动，轻点左键，长按右键，长按后滑动拖拽，双指滚动。移动事件按显示帧合并，按键前先发送位移。鼠标可移出共享窗口。点击鼠标图标可暂停触控板手势并缩放画面，无需重连。暂停不会撤销系统授权，选择「忘记授权并结束」可删除两类恢复令牌并结束会话。视频与输入直连。

鼠标和键盘按钮按实际授权显示，开启时图标变为亮玉绿色，关闭时白色，轻触有水波纹和系统触感。键盘展开时保持分屏、小窗或全屏的视频尺寸，远程快捷栏覆盖在键盘上沿，画面下部可能被遮挡。点击视频外的聊天区域可退出远程输入。快捷键横向滚动，修饰键点按一次生效，双击或长按锁定。输入法提交组词结果，不同步拼音过程。只在点击「粘贴到电脑」时读取手机剪贴板文本，写入电脑剪贴板并发送 Ctrl+V，目标应用需要支持该快捷键。

按视频实际显示像素、缩放比例和温度自动调节画质。连续两次采样发现解码耗时或丢帧率过高才降档，连续四次恢复后再放宽上限。Android 10 起使用系统温度状态。性能数据默认关闭，可在共享来源菜单查看解码帧率、丢帧率、往返时间、解码器和缓冲类型。RTT 不代表画面端到端延迟。

聊天与终端共用顶部滑动托盘，原概要按钮改为屏幕预览。点击后在聊天区上方打开可调高度的分屏预览，保留输入框。悬浮小窗可拖动和双指缩放，位置限制在消息区域。全屏返回时恢复之前的布局。三种布局共用同一个视频接收端，切换时保留聊天草稿。每次由用户主动开启，要求 Bridge 提供 desktop_preview_v5。系统允许时可在同一设备上恢复上次选定的来源。共享来源菜单支持在最多四个来源之间切换，在电脑上重新选择或忘记授权并结束。全屏默认匹配画面方向，支持手动切换横竖屏，退出恢复原方向设置。分屏按比例计算初始高度，用户拖动后保留手动比例。分隔条靠近完整显示视频所需的高度 14 dp 时吸附，手指偏离 26 dp 后释放。受聊天区保留高度限制时不裁切视频。页面不持久化打开状态，退到后台、离开、切换会话或失败时销毁播放器并尝试停止。使用 Kotlin 和 WebRTC SurfaceViewRenderer 接收单向视频，支持双指缩放。正式版首次使用提示下载或导入匹配的 sidekick-video.apk，确认安装后重新打开预览。无需麦克风或摄像头权限。

首次连接用 PeerConnectionFactory 查询 H.264 受限基线解码能力（packetization-mode 1，Level 3.1 以上），只在启动预览时传递能力。手动重试改用 VP8。码率控制由 Rust 发送端读取 WebRTC 接收报告完成，App 不额外上传网络统计。

## 2026-12-19　多 Agent 后台任务

独立任务通知按原生任务编号和调用编号合并。Claude 明确上报的后台任务可以跨用户轮次持续计时，收到完成、失败或停止后不被迟到的进度重新激活。离线或只读回放不显示实时运行。Pi/OMP 使用执行结束标志，ACP 的轮询按任务编号归并。后台派发成功不等于执行完成。只有关联子会话才允许跳转，其余任务尽量显示现有结果摘要。

## 目录

- [1. 技术栈总览](#1-技术栈总览)
- [2. 模块布局](#2-模块布局)
- [3. 协议与 proto 同步](#3-协议与-proto-同步)
- [4. Noise on Android（已选型并完成互操作验证）](#4-noise-on-android已选型并完成互操作验证)
- [5. 登录与配对流程](#5-登录与配对流程)
- [6. UI 规格](#6-ui-规格)
- [7. 本地存储](#7-本地存储)
- [8. 网络与生命周期](#8-网络与生命周期)
- [9. 测试与验收](#9-测试与验收)
- [10. 后续（P6+）](#10-后续p6)

## 1. 技术栈总览

| 用途 | 坐标 | 最新版本 | 备注 |
|---|---|---|---|
| 语言 | `org.jetbrains.kotlin` | **2.4.21**（10-08） | 2.5.0-RC 已出，正式版预计 2026-12 |
| Gradle | `com.android.application` | AGP **9.5.2** + Gradle **9.6.0** | Kotlin 2.4+ 兼容 Gradle 9 |
| SDK | — | compileSdk/targetSdk **37.1**，minSdk **26** | Compose 1.13 要求 compileSdk 37.1 |
| UI | `androidx.compose:compose-bom` | **2026.11.01**（11-19） | Compose 1.13 / Material3 1.5.0；深色 + 浅色双主题（跟随系统 / 深色 / 浅色三档切换，持久化于 SecretStore；支持可选 `dynamicColorScheme`）；Edge-to-Edge 系统栏适配 |
| 导航 | `androidx.navigation3:navigation3-*` | **1.2.2**（11-18） | Navigation 2.x 已进入维护模式；新项目用 Nav3 |
| 生命周期 | `androidx.lifecycle:lifecycle-*` | **2.11.1**（11-18） | `ViewModel` + `collectAsStateWithLifecycle` |
| DI | `com.google.dagger:hilt-*` / `androidx.hilt:*` | **2.60.1**（07-07）/ **1.4.0**（07-01） | KSP；`hiltViewModel()` 在 `hilt-lifecycle-viewmodel-compose` artifact |
| protobuf | `com.squareup.wire:wire-*` | **7.2.2**（11-17） | 只生成 message（不用 wire-grpc） |
| HTTP/WS | `com.squareup.okhttp3:okhttp` | **5.5.1**（10-22） | 5.x 稳定线；不用 `java.net.http`（无 WS） |
| DB/缓存 | `androidx.room3:*` | **3.0.3**（09-09） | Room 新 major 线（旧线 2.x 止于 2.8.5） |
| 数据存储 | `androidx.datastore:datastore*` + `datastore-tink` | **1.3.0**（10-21） | 1.3.0 起官方内置 Tink AEAD（`AeadSerializer`）——**替代已弃用的 `security-crypto`/`EncryptedSharedPreferences`，禁止引入后者** |
| 敏感密钥 | Android Keystore | — | Noise 静态私钥优先 `AndroidKeyStore`（`PURPOSE_AGREE_KEY`）；拿不到私钥时 fallback：datastore-tink 存 raw key |
| 登录浏览器 | `androidx.browser:browser` | 最新 | Custom Tabs 承载 GitHub OAuth |
| 扫码 | `com.google.zxing:core` + `androidx.camera:camera-*` | **3.5.4** / **1.7.0**（11-18） | 100% 离线 YUV 解码（含反色适配暗底终端 ASCII 二维码），无需 GMS 动态模型；`PreviewView` 使用 `COMPATIBLE` 模式 |
| 后台 | `androidx.work:work-*` | **2.12.0**（09-23） | + ForegroundService 前台保活 WSS；推送见 §10 |
| Noise | `org.bouncycastle:bcprov-jdk18on` + 纯 Kotlin 状态机 | **1.87** | 见 §4，已通过 `flynn/noise` `interop_vectors.json` 字节级互操作验证 |
| JSON | `org.jetbrains.kotlinx:kotlinx-serialization-json` | 随 Kotlin 插件最新 | REST 响应、enroll 载荷 |
| Markdown | `org.jetbrains:markdown` | **0.7.18**（10-15） | 只取 GFM AST（`GFMFlavourDescriptor` + `MarkdownParser`，`assertionsEnabled=false` 容错半流式输入），渲染仍是 `ui/MarkdownContent` 自研 Compose 层，见 `ui/MarkdownAst.kt`；换渲染库会丢掉现有字号/表格/代码卡规格，故不引入 |
| 端侧 LLM | `com.google.ai.edge.litertlm:litertlm-android` | **0.20.0** | `:core:llm`；`MiniCPM5-2B` / `LFM3-1.7B` 本地推理，`AUTO` / `GPU` / `CPU` 三档后端，见 §10 |
| 测试 | JUnit + Robolectric + Compose UI test | 最新 | `core/*` 纯 JVM 模块可脱离 Android 测 |

## 2. 模块布局

```
app/android/
├── settings.gradle.kts / build.gradle.kts / gradle/libs.versions.toml
├── proto/                     # 从 ../server/proto 同步的 remote.proto（scripts 管理）
├── scripts/
│   └── sync-proto.sh          # 校验/同步 proto（§3）
├── core/
│   ├── protocol/              # Frame 编解码、分片重组（纯 JVM，不依赖 Android）
│   ├── noise/                 # Noise 握手 + transport（spike 后定实现）
│   ├── relay/                 # REST client + WSS client + token 管理
│   ├── store/                 # Room 3 实体/DAO、DataStore(tink 加密) 敏感项
│   ├── llm/                   # LiteRT-LM 端侧推理封装（模型下载 / 加载 / 3 档后端）
│   └── ansi/                  # ANSI SGR → AnnotatedString 解析器（纯 JVM）
└── app/
    ├── data/                  # Repository、会话订阅、LocalAiCoordinator（智能标题 / 会话摘要）
    ├── di/                    # Hilt modules
    ├── ui/                    # Compose screens + components
    ├── util/                  # 通用工具
    ├── vm/                    # ViewModels
    ├── nav/                   # Navigation3 路由
    ├── service/               # ForegroundService（WSS 保活）
    └── MainActivity.kt
```

`core/protocol`、`core/noise`、`core/ansi` 必须是**纯 Kotlin/JVM** 模块（无 Android 依赖），
保证可 JUnit + Robolectric 单测，也方便拿 Go 端测试向量做互操作。`core/llm` 是 Android library
（依赖 `com.google.ai.edge.litertlm:litertlm-android` 0.20.0），只在 `app` 层经
`LocalAiCoordinator` 调用，`AUTO` / `GPU` / `CPU` 三档推理后端与低电量暂停均在这里实现。

## 3. 协议与 proto 同步

- `proto/remote.proto` 是 server repo 文件的**拷贝**，不手改；
  `scripts/sync-proto.sh`：
  1. `cp ../server/proto/sidekick/v1/remote.proto proto/`；
  2. CI 里对比两文件 SHA-256，不一致 → fail（防止协议漂移）。
- codegen：Wire Gradle plugin，`com.squareup.wire` 生成 Kotlin 类到 `build/generated`。
- `Frame` 序列化 → `core/noise` 分片（总纲 §3.4 帧格式：`u48 msg_id | u8 flags | u16 len | payload`，
  `chunk_len ≤ 60000`，单 Frame ≤ 8MiB，`LAST=1` 重组）→ Noise 加密 → WS binary。
- 应用层约定：request `id` 单调递增不复用；响应按 `reply_to` 配对，60s 超时；
  `version != PROTOCOL_VERSION_1` 的 Frame 直接忽略并 log。

## 4. Noise on Android（已选型并完成互操作验证）

目标：与 Go `flynn/noise` 的 `XXpsk3`/`KK` + `25519_ChaChaPoly_BLAKE2s` 完全互操作。

已选方案：**`org.bouncycastle:bcprov-jdk18on:1.87` 原语 + 纯 Kotlin `NoiseHandshake` / `NoiseSession` 状态机**（`core/noise` 模块）：
- 使用 BouncyCastle `X25519`、`ChaCha20Poly1305`、`Blake2sDigest` 实现 Noise `CipherState`、`SymmetricState` 与 `XXpsk3`/`KK` `HandshakeState`。
- 通过 Go 端 `internal/noise` 生成的 `interop_vectors.json` 完成字节级互操作单测（含 `XXpsk3` 配对、`KK` 断线重连双向加解密与错误 PSK / 静态钥拒绝）。

密钥存储：使用 `DataStore` + Google `Tink` AES256-GCM AEAD（`SecretStore`）持久化 32B 静态 X25519 私钥、device token 与 peer pin 表（`AndroidKeyStore` 作为 Tink master key）。

## 5. 登录与配对流程

### 登录（GitHub OAuth + TOTP）

```
App → Custom Tab: GET /auth/github/start?redirect_uri=sidekick://auth/callback
   → GitHub 页面 → 回调 sidekick://auth/callback?code=…&state=…
   → POST /auth/token/exchange {code}        （relay 校验 state+code）
   → 200 {access,refresh}                    （TOTP 未启用或已验证）
   → 202 {mfa_ticket}                        （TOTP 已启用）
        → POST /auth/totp/verify {mfa_ticket, code} → {access,refresh}
```

- `AndroidManifest` 注册 `sidekick://` scheme intent-filter（`VIEW` + `DEFAULT` + `BROWSABLE`）。
- token 存 DataStore（`datastore-tink` `AeadSerializer` 加密）；access 过期前 1min 主动 refresh；
  refresh 失败 401 → 清 token 回登录页。
- TOTP 绑定在 `settings`：`POST /auth/totp/enroll` 拿 `otpauth://` URI → 显示 QR
  （`qrcode` 库本地渲染，不要外传 secret）→ `confirm` 首个 code → 展示 10 个 recovery codes
  （一次性，提示"只显示一次，请离线保存"）。

### 配对（bridge enroll + Noise pin）

0. **设备标识**：首次登录成功后立即生成 Noise 静态密钥对并
   `POST /devices {kind:"phone", name:机型, pubkey}` → 得 `device_id`（持久化，
   设备列表/吊销/WSS 都以它标识本机）。
1. `settings` → "添加电脑" → CameraX 扫 bridge 终端 QR：
   `{"v":1,"relay":"wss://…","eid":"…","pk":"…","psk":"…"}`（或手输 6 位 `user_code`）。
   QR 页同时显示 bridge 公钥指纹（`sha256(pk)` 前 12 hex），与电脑上
   `sidekick-bridge whoami` 输出核对。
2. `POST /devices/enroll/approve {eid|user_code, device_id}` → 绑定 bridge 到账号。
3. 打开 `/ws/device` → 收到 `paired_devices` → 对 bridge 发起 **XXpsk3**（psk 来自 QR）；
   成功后把 bridge 静态公钥 pin 进本地；psk 用完即弃。
4. 之后每次连接走 **KK**；`remote_static ≠ pinned` → 拒绝连接并提示"设备密钥已变更"
   （不自动重配，防静默 MITM）。

降级：无相机权限 → 手输 `user_code` 走 approve；psk 缺失时 **禁止**降级为无 psk 握手
（那是 MITM 入口），直接报错让用户重新生成 QR。

## 6. UI 规格

聊天页通过右上角菜单搜索已加载的消息正文、附件名与系统事件，每轮计一次，默认定位最近匹配。流式生成时模型名旁仅保留转圈，工具状态由执行区展示。附件批量下载仅显示当前筛选下尚无下载记录的项目数。


### 双主题视觉体系（Dark & Light）

- **三档主题切换**：支持 `system`（默认跟随系统）/ `dark`（Obsidian `#0C0E12` 终端暗色工作台）/ `light`（Crisp Daylight `#FFFFFF` 亮色工作台），可在 `settings` 顶部分段切换并持久化于 `SecretStore`（退出登录后保留）。冷启动通过 `values/themes.xml` 与 `values-night/themes.xml` 匹配窗口背景色，避免闪白/闪黑。
- **终端原生层次与 WCAG AA 对比度**：列表与分组采用 `0.5dp` hairline 分隔行与 Material 3 `PrimaryTabRow` / `PullToRefreshBox`（去除了多余卡片边框、装饰性圆角底块与无限呼吸圆点）；`SidekickExtendedColors` 统一管理 `#34D399`（Dark）/ `#047857`（Light）状态强调色、聊天气泡色、代码块色与快捷键键帽色；Tool 色板按深/浅底色分别满足 AA 对比度并映射于 `ui/Icons.kt`。
- **高对比度终端画布与性能保障**：`Terminal` 视图在浅色主题下依然保持暗色终端画布（`#0B0E14` + 圆角边框容器）；图片缩略图/海报解码、QR 生成、附件元数据解析与长 scrollback（`>200` 行）ANSI 分块均在后台线程执行；交互控件满足最小 `48dp` 触控区与大字号 `defaultMinSize` 自适应布局。
- **Edge-to-Edge 与键盘适配**：启用 `enableEdgeToEdge` 并随当前主题切换亮/暗状态栏及导航栏图标；`session` 底部输入栏适配 `imePadding()`。

| 路由 | 内容 | 验收要点 |
|---|---|---|
| `login` | GitHub 登录表单 → Custom Tab（Debug 包另带回环地址快速填入与 `POST /auth/dev/login` 本地开发登录） | 未登录冷启动必到；返回键退出 App |
| `login/totp` | 6 位 code 输入 + recovery code 入口 | 错误 code 抖动提示 |
| `home` | 电脑列表（`0.5dp` hairline 分隔、在线/离线区分与错误重试） | 下拉刷新 `/devices` |
| `bridge/{deviceId}` | `PrimaryTabRow`（"会话/全部历史"）+ `PullToRefreshBox` + 虚拟化 `StartSessionSheet` | `Subscribe(updated)` 实时改 `LIVE` 徽标 |
| `session/{sid}` | 单行极简顶栏（`<-` + 工具文字锚点 + 无边框 `Chat / Terminal` 下划线切换 + `...`）与自动显隐标题/状态条；底部输入栏 | 见下 |
| `pair` | 离线 ZXing 扫码（`TextureView` `COMPATIBLE` + 反色解码）+ 手输降级 + 返回前台权限刷新与系统设置跳转 | 全流程 ≤3 屏（Demo 演示模式同样进入真实 `PairContent`） |
| `settings` | 外观主题（跟随系统/深色/浅色）、账号信息、TOTP 绑定、设备管理（标注本机/吊销）、登出 | 吊销 remote 设备立即生效；主题即时生效并持久化 |

`session/{sid}` 交互与输入栏：
- **统一 Chat 单视图（已无 Terminal tab）**：会话页只有聊天流一个视图，不存在 `Chat / Terminal` Tab 行；终端输出不再以独立全屏视图呈现，仅在 `/` 命令补全面板的「终端实时 `>_`」PTY 直通模式内展示尾部若干行（用于交互式菜单选择）。顶栏为自适应极简样式：`<-`、工具名称点击锚点与溢出菜单；进入页面或切换 Tab 时完整标题、连接状态、`session_id` 与终端 `ANSI · N 行` 信息条自然展示 `2.4s` 后平滑收起，弹出键盘、点击对话/终端空白处或向下滚动阅读时自动收起键盘/弹窗与标题条；当手指向上回拉、断开连接、回到前台或点按顶栏工具锚点时自动唤出或固定原标题条，且各悬浮操作按钮统一降为 `1dp` 轻阴影与 `0.5dp` hairline 轮廓。
- **底部悬浮输入框（ChatGPT 风格一体化胶囊）**：自适应 `navigationBarsPadding().imePadding()`；内部为 `16sp/23sp` 无边框文本域（IME action=send 等价于 `submit=true`）、左下角 `+` 多媒体附件面板与可折叠终端快捷键键帽开关、右下角高对比度圆形发送按钮（`↑`）；待发送附件以紧凑条展示在胶囊上方；支持消息引用回复条（`QuotedMessageBanner`）、`@` 工作区文件补全浮层（`ListFiles` E2E RPC）与 `/` CLI 命令补全浮层（`ListCommands` E2E RPC，融合核心内置命令保底含 `/compact` 与磁盘动态发现，并支持「终端实时 `>_`」PTY 直通兜底）。
**输入框获焦时**发 `Presence{REMOTE,typing=true}`（节流 1s），失焦发 false；
对端 `Presence{LOCAL}` 时输入栏上方显示"本地正在输入…"banner（不锁输入，只提示）。

**Chat 视图**（`STREAM_MESSAGES` + `StreamingDraft`）：
- **类 ChatGPT 实时流式响应**：发送消息后立即在对话流底部展示乐观 User 气泡与 `StreamingAssistantTurn`（等待首字时展示紧凑思考指示，收到 `SessionEvent.draft` 后通过逐帧 typewriter 动画与末尾 `▍` 光标平滑渲染 Markdown）；当结构化 `Message` 落盘或原位增量更新完成时无缝切换为正式消息卡片；若新会话初始 `conversation.id` 为空，通过 `_pending_<sid>` 临时分区与 `SessionEvent.updated` 自动迁移并绑定历史库；
- **去重框流式排版（类 ChatGPT / Claude 移动端）**：User 消息为右侧 `RoundedCornerShape(22.dp)` 柔和圆角气泡（`16sp/23sp`）；Assistant 回复**直接铺在纯净主画布上**（浅色为纯白 `#FFFFFF`，深色为 `#0B0E14`），顶部仅极简工具头像+模型名（`15sp` SemiBold + `22dp` 图标），底部附轻量引用回复（`FormatQuote`）与复制按钮；
- `text` 渲染增强 Markdown（类 ChatGPT 移动端字号：正文 `16sp/26sp`、标题 `21/19/17sp`、行内代码 `14sp`、代码块 `13.5sp/20sp`；支持表格 / 语法高亮 / 引用块 / 分割线 / 加粗 / 列表）；
- `thinking`、`tool_call`/`tool_result` 采用轻量无边框内联折叠条，点开才展开等宽 JSON/输出；
- `media` 媒体卡片：支持真实 PNG/JPEG/WebP 缩略图预览与全屏双指缩放灯箱（自动触发 `GetMediaRequest` 拉取并校验原图）、视频封面与全屏 `VideoView` 播放弹窗（点击后加密拉取并播放）、内联 `MediaPlayer` 音频波形与进度播放条，以及底部图片/视频/音频选择后分块加密上传（`UploadMediaRequest` ≤ 16 MiB）并以 `@rel_path` 发送给会话；
- **工作区面板「文件」tab（只读目录浏览）**：顶部「改动/分支」胶囊打开的工作区面板新增第三个 tab `文件`（顺序 `变更 Diff` | `文件` | `Neovim`，另两个 tab 行为不变）。用 `ListDirRequest` 逐级浏览会话工作区：面包屑每段可点、目录在前文件在后、当前目录内本地过滤（不发 RPC）、单目录 1000 项上限提示、系统返回键先回上一级（到根目录才关面板）、按会话记住上次停留目录；点文件用 `ReadFileRequest` 分页读取（`limit=0` 即 bridge 默认 256 KiB，`!eof` 时底部「加载更多」按 `next_offset` 续读）。查看器为全屏 Dialog：文本 = 等宽 + 行号 + 横向滚动 + 复制按钮 + `dev.snipme:highlights-jvm` 语法高亮（18 种语言，扩展名不支持或文本 > 200 KiB 时退化为纯等宽，高亮在 `Dispatchers.Default` 上算）；图片（png/jpg/jpeg/webp/gif）按 1 MiB 分块拉整文件后解码预览（降采样到 2048）；其余 `is_binary` 文件显示「无法预览二进制文件」+ 大小；`truncated` 提示「文件超过 2 MiB，仅显示前 2 MiB」。手机仅从主机读取文件。完整下载使用独立的分片请求，最多 512 MiB，每片不超过 1 MiB，遇到旧主机截断时提示升级。
- **下载和预览**。从会话「附件」进入下载记录。聊天文件链接按工作站和完整路径复用本地副本，先检查已保存的系统文件，再检查应用缓存。两者均不可用才重新拉取。重开链接不主动查询远端版本，同路径内容更新后可在下载记录点重新下载。普通文件按类型打开，类型不明确或系统找不到处理程序时，通过系统选择器提供通用只读打开和分享。APK 保留专用安装流程。主动下载采用应用级队列，最多并发三项，进程重启后未完成的任务可手动继续。有 SHA-256 的媒体可复用校验前的分片，工作区文件重新读取。Android 10 及以上通过 MediaStore 发布到各类公共目录下的 Sidekick 文件夹，旧系统用系统文件选择器保存。公共文件独立于缓存清理。
- **文档**。聊天中的 HTML 和 SVG 缩略图高度为 208dp，串行生成，使用像素预算缓存。点击后打开离线预览，可切换源码或直接复制。Markdown 使用原生排版。
- **模型与思考强度的默认配置**：会话设置面板「模型与思考控制」标题右侧提供 `设为默认` / `更新默认` / `已默认` 按钮，不附加说明小字。`设为默认` 直接保存当前可见组合；`更新默认` 弹出当前/默认对比，可「更新为当前」或「取消默认」；`已默认` 点开后确认取消。默认按 tool 分开，读取/保存/取消走 `GetAgentDefault` / `SetAgentDefault` / `ClearAgentDefault`，bridge 在新会话握手后套用，恢复旧会话不套用。
- **同机 Agent 工作移交（Handover）**。从会话页或工作站移交到同目录新会话或已有会话。默认发送来源 Agent、会话 ID、工作区和填写的指令。用户可以插入简介，也可以开启近期上下文。移交请求最长等待 120 秒。目标页面按工作站和目标 SID 一次性领取回执，点「查看」可核对 `handed_over_prompt` 原文。缺少来源或请求的上下文时明确提示，回执不写入聊天记录，不重发。
- **旁白追问独立浮层（`BtwBottomSheet` + `BtwQuery` RPC）**：`/btw` 不再寄生在主聊天流中。可通过主输入框输入 `/btw [问题]`（最高优先级拦截，先于待处理审批/提问卡片执行且兼容带引用正文）、`/` 补全选择 `btw`、长按任意回复/消息点 `"旁白追问 (/btw)"`、审批/提问卡片右上角 `"旁白"` 快捷按钮以及顶栏更多菜单随时拉起可展开的 `BtwBottomSheet`；支持附带引用上下文、多轮旁白追问、取消、失败重试与一键复制，且无论会话是否运行、是否挂着审批或提问卡、或是 PTY/历史会话均可正常作答；
- **上下文压缩系统分隔条与专项命令处理**：`/compact [focus]`、高占用提醒条与设置页「压缩」统一走 `CompactSessionRequest`；时间线对 `UiPart.SystemEvent` 渲染居中的 `SystemEventDividerRow`（`compact_started` 转圈 → 原地更新为 `compact_completed` token 对比或 `compact_failed` 错误提示），后续对话不代表压缩成功，离线历史缺少结果时显示「压缩结果未确认」。同一条压缩消息的旧进度不能覆盖终态，未受理的请求解除等待并提示原因。压缩进行中自动抑制伪造的 `"思考中…"` 流式草稿；`/context` 命令则直接打开会话设置与用量面板，不再当普通文本发给模型；
- 底部 sticky "回到底部" 悬浮按钮，未上翻或主动发送时自动滚底；遇到 `reset` 时先从 `after_seq=0` 获取最新页，成功后再在 Room 事务中替换旧记录。增量历史按游标补齐，收到迟到响应时检查最新消息的编号和内容。普通增量页只在发生冲突时补缺，重置页冲突时保留本地记录并重新同步。

**Terminal 视图（已移除，保留 PTY 直通兜底）**：独立全屏 Terminal tab 已删除，统一为 Chat 单视图。
  `STREAM_SCREEN`/`core/ansi` 仍保留在协议与 core 层，用途收窄为：
  `/` 命令补全面板的「终端实时 `>_`」模式展示 PTY 尾部 ~8 行（交互式菜单的 ↑/↓/Tab/⏎/Esc 键帽），
  以及 `structured_history=false` 会话的兜底上下文；不再提供全屏终端渲染、字号缩放与复制屏幕条。

**会话/历史列表**：
- 会话管理和历史记录共用双行布局，左侧 Agent 图标与右侧状态图标垂直居中。标题使用 14sp 半粗体，第二行使用 12sp 常规体，行间距 2dp。历史记录的更新时间和关联数量分别对齐标题和预览。
- 历史记录第二行显示来源和消息预览。缺少有效预览和来源时显示工作目录名，目录也为空时显示「暂无消息预览」。
- 点 history entry → 若 `resumable` → `StartSessionRequest{tool,cwd,resume_conversation_id}`；
  成功后跳 `session/{sid}`。

## 7. 本地存储

Room（`sidekick.db`）：

```kotlin
@Entity(tableName = "sessions", primaryKeys = ["bridgeId","sid"])
data class SessionEntity(bridgeId: String, sid: String, tool: String, cwd: String,
    title: String?, convId: String?, live: Boolean, lastActivityMs: Long, updatedMs: Long)

@Entity(tableName = "messages", primaryKeys = ["bridgeId","convId","seq"])
data class MessageEntity(bridgeId: String, convId: String, seq: Long, role: String,
    partsJson: String, createdMs: Long, model: String?)

@Entity(tableName = "history", primaryKeys = ["bridgeId","convId"])
data class HistoryEntity(bridgeId: String, convId: String, tool: String, cwd: String,
    title: String?, preview: String?, updatedMs: Long, liveSid: String?)
```

- `messages` 的 `reset` = `DELETE WHERE convId=?` 再重拉；`seq` 不回插，防脏数据。
- 敏感项（DataStore + `datastore-tink`，key 存 AndroidKeyStore）：`refresh_token`、
  `noise_static_priv`、`peer_pins`（Map<deviceId,pubkey>）、`last_bridge_id`、
  以及外观偏好 `theme_mode`（`system|dark|light`，登出保留）。
- 模型+思考强度默认配置不写入 Room/DataStore，由 bridge 保存在 `<state_dir>/agent-defaults.json`；手机只持有当前会话的临时 UI 状态。

## 8. 网络与生命周期

- `core/relay`：`OkHttpClient` + `newWebSocket("wss://…/ws/device", headers)`；
  token 401 → 先 refresh 再重连，refresh 也 401 → 登出回 login。
- 重连：指数退避 1s→…→60s + 20% jitter；`CONNECTING/CONNECTED/OFFLINE` 状态
  `StateFlow` 暴露给 UI（顶栏连接点）。
- 生命周期：App 前台启动 `ForegroundService` 和 WSS。仅连接正常且存在执行中的会话时持有部分唤醒锁，每段连续工作最多 30 分钟，全部空闲、等待用户或断网即释放。
  退后台 → service 保留但允许系统回收 → WorkManager `NetworkType.CONNECTED` 约束下
  周期重连窗口（v1 只保证前台体验，后台推送 §10）。
- `presence` 与 `Input`/`Keys` 走当前活跃 WSS；会话切换时 `UnsubscribeRequest`。

### 内存与断线恢复

- 每次 WebSocket 连接单独管理工作站的解码和推送协程。原始帧队列每站 1024 项，解码后推送队列每站 256 项。整条连接共用 24 MiB 预算，按原始帧字节和解码后推送的序列化大小计费，不代表实际堆占用。超限结束连接，走重连、重新订阅和历史恢复。未持久化的临时事件不能保证恢复。
- 首次读取已有缓存时，优先按完整轮次加载约 100 条。最多加载 200 条、4 MiB 消息 JSON，至少保留最新一条。超出窗口的阅读位置回到最近一页，向前翻页仍可继续读取。搜索、附件和引用跳转可主动展开全部本地记录。
- 端侧推理无论成功、失败或取消均在释放互斥锁前恢复闲置卸载。内存压力到来时，等正在执行的推理结束再卸载。
- Android 11 及以上将最近一次采样写入系统的进程退出记录。sk1 的 t 是采样时刻的 Unix 秒数，net 和 ws 表示网络与中继状态，llm 表示模型加载状态，heapMiB 和 nativeMiB 是 Java 堆与原生堆分配量，peakKiB 为队列采样峰值，full 标记进程是否发生过队列溢出，trim 为最近的内存回调级别。采样由事件触发，间隔至少两秒，系统可能没有保存最后一次变化。无正文、地址、会话标识和密钥。

### 后台资源与通知

- 工作站上线仅刷新对应工作站，连接中断时暂停周期发现。ntfy 随中继状态切换，收到消息后保存游标。在线和离线的完成、审批、异常提醒共用偏好，离线载荷不含回合耗时，最短耗时筛选只适用于在线完成事件。
- 常驻通知优先展示会话标题和动作。多任务展开按待审批、待回答、异常、运行中排序，最多四条，点按进入优先会话。单任务由头像标识 Agent，多任务展开列表用名称区分。关闭预览后隐藏任务正文、问题和会话标题。自动载入媒体不发布下载通知，主动下载每秒最多更新一次系统通知。
- 图片缓存上限为堆的十分之一，限制在 4 至 32 MiB。消息解析、Markdown 和代码高亮按文本长度估算成本。界面隐藏时收缩缓存，内存紧张时清空渲染缓存。后台仍持久化消息，停止展示后暂停聊天分组与附件索引计算。

## 9. 测试与验收

- [x] **JUnit/Robolectric**：`core/protocol` 分片重组（含乱序/丢片/8MiB 边界）、
  `core/ansi` SGR 解析（真彩/256 色/属性）、
  token 刷新逻辑、`NoiseInteropTest` 与 `flynn/noise` 互操作向量、`core/store` SecretStore/Room 单测。
- [x] **Compose UI test**：登录按钮/认证流、`HomeScreen`/`BridgeScreen`/`SessionScreen` 渲染与输入栏交互（`AppUiTest`）。
- [ ] **手工 e2e**（真机里程碑验收，待有真机/Docker Compose 环境时实测）：
  1. 未登录冷启动 → GitHub 登录 →（若开 TOTP）TOTP → home；
  2. 扫码 → bridge 出现在 home；
  3. 进入一个 codex live session → 统一 Chat 视图正常流式渲染（无 Terminal tab）；
  4. 输入 `hello` 发送 → tmux 里出现 → 收到新 Screen/Message；
  5. `Esc`/`Ctrl-C`/`↑` 快捷键生效；
  6. 手机切飞行模式 → "离线"提示 → 恢复后自动重连且消息不丢（`after_seq` 续传）；
  7. 在电脑上 nvim attach 同一会话输入 → 手机显示"本地正在输入"；
  8. 吊销该手机设备 → App 被迫登出/断连；
  9. `structured_history=false` 的无历史工具会话 → 仍为统一 Chat 视图（无 Tab 行），可通过「终端实时 `>_`」PTY 直通操作交互式菜单；`antigravity` (`agy`) 与 `codex/claude/pi/devin` 均使用统一 Chat 单视图。

## 10. 后续（P6+）

- **后台离线推送（已落地）**：除前台服务内的本地通知（`service/AgentEventNotifier.kt`：`回合完成` / `回合完成（静默）` / `审批与提问` / 实时工作状态四渠道，含内联 `RemoteInput` 快捷回复与快捷审批）外，现已支持零三方依赖的 **UnifiedPush 原生分发器协议**（ntfy / Sunup / NextPush）与 **ntfy HTTPS 主题 URL 直连**（见 `service/UnifiedPushManager.kt`、`service/UnifiedPushReceiver.kt`、`service/NtfySubscriber.kt`、`ui/OfflinePushSettings.kt`）。直连模式下应用自己订阅主题（`GET <topic>/json`，持久化 `since=` 游标，进程被杀后靠 ntfy 12 小时缓存补发；relay 隧道在线时暂停订阅以避免重复），**不要在 ntfy 客户端里重复订阅同一主题**，否则会收到两条。手机有活跃 WSS 时跳过远程推送以避免重复提醒；手机锁屏或后台被杀时，Relay 仅通过推送通道发送脱敏事件头（`kind`/`bridge_id`/`bridge_name`/`sid`/`tool`），聊天正文仍保持端到端加密。
- **模块化代码组织**：`vm/` 拆分为 `SessionUiModels.kt` / `AuthViewModel.kt` / `HomeViewModel.kt` / `BridgeViewModel.kt` / `SessionViewModel.kt` / `PairAndSettingsViewModels.kt`；`ui/` 拆分为 `SessionScreen.kt` / `SessionHeader.kt` / `ChatTimeline.kt` / `SessionMediaDialogs.kt` / `MarkdownRenderer.kt` / `ChatComposer.kt` / `OfflinePushSettings.kt`。
- **端侧 LLM（已落地）**：`:core:llm` + `LocalAiCoordinator` 接入 LiteRT-LM 0.20.0，支持 `MiniCPM5-2B` / `LFM3-1.7B` 两个模型、HuggingFace / HF-Mirror 直下 `.litertlm`、`AUTO` / `GPU` / `CPU` 三档后端（`GPU` 失败不静默回退）、空闲自动卸载与低电量暂停；同一次推理生成智能标题和单会话概要。标题取自「主题」，内容偏离时从最近有效请求提取并同步修正主题。两者按相同消息序号一起写入 Room 的 session_ai_meta，旧结果不能覆盖新进展。自动更新在回复结束且消息稳定 1.5 秒后触发。系统内存紧张或扣除系统阈值和待加载的权重后可用空间不足 768 MiB 时跳过，后台推理结束立即卸载模型，手动推理沿用用户设置，有匹配缓存时合并新增进展。聊天页、历史列表和手动刷新复用同一会话的生成任务，打开匹配的缓存无需加载模型。
- **历史恢复** 由 SessionRepository 持有。离开聊天页会取消页面等待，应用进程内的恢复与一次延迟重试继续执行。相同工作站、工具、对话和目录复用任务，恢复成功后通过 Room 更新会话列表。
- **粘贴提醒** 仅在聊天页处于前台且窗口有焦点时检查 90 秒内的剪贴板元数据，过滤系统标记的敏感内容。首次聚焦空输入框可主动授权，忽略后可在设置单独开启截图提醒，通过媒体库查询最近的截图名称与相册。轻触提示后才读取文字或添加图片，输入、忽略或超时即收起。
- agy 结构化历史已在 Go bridge 落地（`conversation_summaries.db` + `brain/<uuid>/.system_generated/logs/transcript.jsonl`），App 侧已切换为统一 Chat 单视图（Terminal tab 已删除）。
- **后续（Tier B 超大媒体扩展）**：>48 MiB 超大视频加密 Blob 中继断点续传（`BlobPointer`）、移动端直接录制 Opus 语音条与 Media3 高级自定义控制。
- 多 bridge 并存时的快速切换 UI；session 搜索（Room FTS）。

## 可靠性与并发约定（第二轮架构改造）

- `RelaySocketManager` 发送路径以写锁将「加密 + websocket 写出」原子化，与 Go 端对称（总纲 §8.1）。
- 收到 relay `{error:"peer_offline"}` 控制帧时：所有 inflight RPC 立即失败、pending 握手清理、
  bridge 标记 offline（总纲 §8.5）。
- 普通 resume 的 `StartSessionRequest.attach_existing=true`（有存活属主则挂载而非重复启动）；
  takeover 流程保持 false 以强制新 RPC runtime（总纲 §8.4）。
- resume 失败后 App 只自动重试一次（`RESUME_RETRY_DELAY_MS`，6s），且仅对可能自行消失的错误重试：
  bridge 的 writer flock 冲突（`active writer` / `writer state could not be confirmed`）、provider 自身的
  「already open in another process」、网络瞬断与超时。工作区/tool 被拒等永久错误不重试，直接报错。
  日志见 `adb logcat -s SidekickChat | grep vm.resume`。
- mux/zellij 会话无结构化模型配置通道，模型切换入口对非 RPC 会话显示「先原生接管」。
- 终端 ↔ 流式切换是**进程接管**，不是换视图：RPC→终端会 `Runtime.Stop` 掉 agent 再起 tmux TUI，
  终端→RPC 会 `StopSession` 掉 mux owner 再起新 runtime。因此本轮运行中切换会直接丢弃该轮请求，
  看起来就是「对话被 Abort」。现在两端都拒绝：App 侧 `switchToNativeTerminal` / `takeOverAsRpc`
  用 `isTurnInFlight()`（streaming draft / `SessionConfig.isRunning` / 终端 3s 内有输出）拦住并提示
  「等本轮结束后再切换」，bridge 侧 `SwitchToTerminal` 与 takeover 分支也用
  `conversationBusy` 兜底（日志 `[chat] switch.terminal-refused` / `resume.takeover-refused`）。
- 切回聊天时用量徽标（`Ctx N%`）可能短暂为空：`config_updated` 是无重放的推送，bridge 的用量刷新
  在 goroutine 里跑，推送可能早于订阅建立。App 侧对「完全没有 config」的会话做 3 次有界回读
  （700/1500/1500ms，`shouldBackfillUsage` 判定），已带 model 的快照会话不轮询。

### 聊天历史自动补齐

- 进入会话时先显示 Room 缓存，后台按序号增量拉取。无缓存时请求最新一页，首次请求返回后建立实时订阅，不等待后续重试。
- 会话标识尚未解析时刷新会话列表，绑定后再拉消息。断网时等待连接，失败后间隔 600 毫秒、2 秒、6 秒重试。回前台和重连复用正在执行的检查。
- 仅存活实例进入活动列表。与 Bridge 一致，按工作站、工具、对话编号识别活动实例。活动对话保留在历史分组和搜索中，点击直接进入在线实例，子任务保持只读。不删除缓存，不按目录或旧实例编号推断归属。收到会话关闭事件，或已知 RPC 实例查询配置时明确返回 NotFound，停止当前内容订阅并保留历史供手动恢复。网络超时不视为关闭，重启和终端切换期间沿用原有切换流程。
- 「全部历史」和历史摘要使用只读路由，按对话编号加载缓存、分页和同步历史。打开预览和回到前台都不请求启动、挂接、实时流或额度。点击「恢复会话」后先尝试挂接存活实例，只有明确缺失才恢复进程。预览期间若本地会话表记录了同一对话的活动实例，按钮改为「进入会话」，直接打开该实例。活动列表及升级交接保留原有入口。
- 离开页面会取消检查。重新进入相同会话时若监听已取消则重新建立。已有消息时不插入同步进度条，空会话保留加载状态。

## 2026-12-17 会话职责与写入顺序

SessionViewModel 负责组装屏幕状态、切换路由和分派事件，仍包含终端切换、发送与配置操作。沿用现有订阅协调器，不增加连接。构建前运行主仓库的 `scripts/check-boundaries`，检查数据层对界面层、会话控制器对 ViewModel 的直接依赖。

| 位置 | 责任与时序 |
|---|---|
| `vm/session/MessageWriter` | 收到事件时固定工作站、会话和对话编号。空闲时聚合 32 ms，每批最多 64 条。写入落后时等待上一批。确认正式编号前等待已接收写入完成，退出时排空已接收消息。失败重试两次，当前会话仍失败则触发补拉。 |
| `data/TranscriptRepository` | 同一对话的历史请求按 64 个互斥锁分组串行，实时写入独立。Room 在事务内迁移临时记录，只补正式分区缺失的序号。历史回包入库时检查尾部，保护并发的实时记录。 |
| `vm/MessageSyncCoordinator` | 区分进场同步与缺帧补拉。相邻补拉请求合并，在路由改变时取消待执行工作。 |
| `vm/session/SubscriptionCursor` 和 `StreamingCoordinator` | 订阅按代重置游标，旧轮次不改变新轮次水位。只有中间草稿可以延迟，结束后取消待显示草稿。 |
| `vm/OptimisticMessageStore` 和 `vm/session/RuntimeRequests` | 待发送气泡按锚点一一核对。问答、审批按提交实例确认，远端已解决、换会话或重试后均拒绝旧请求回滚。 |
| `vm` 中的控制器和 `data/MediaRepository` | 侧问、Agent 默认项、文件浏览与下载各自管理任务。媒体缓存及并发限制由仓库共享。工具摘要由数据层解析，聊天和本地 AI 共用。 |

Chat 工作区和外层目录选择器共用 WorkspaceEntryRow 和 FileTypeIcon。图标由 Android 仓库 scripts/file-icons.cjs 从 Material Icon Theme 生成，APK 内置映射与 PNG，先匹配完整文件名，再匹配最长复合扩展名。目录按名称和展开状态匹配，未命中时保留通用图标。变更标识取自工作区上下文。

聊天页的分支胶囊直接打开工作区文件。本轮有后台任务时，胶囊切换到任务数和状态，运行时显示耗时和动态条，查看结束状态后恢复分支。任务胶囊显示期间可从更多菜单打开文件，历史任务也可从更多菜单进入。以最后一条用户消息分隔本轮和历史，按子会话编号合并已加载的工具事件和历史。主轮次不活跃时历史中的运行状态仅作上次记录。任务面板打开时刷新历史，存在关联记录才能打开只读详情。Codex 的 Fork 使用独立启动目标，等待本轮结束并确认后创建分支。

重新订阅时，首条配置事件会撤下旧卡片。待答请求按编号和题目恢复选择与草稿，沿用原截止时间。可选提问仅在卡片内提交，普通聊天输入不受影响。限时通知随问题到期消失。已结束问题的文字可手动取回输入框，切换会话或进程退出会清除内存草稿。

回归时检查 MessageWriterTest、RuntimeRequestsTest 和 DatabaseTest。进程被强制终止时，尚未写入的内存批次仍需依靠重新连接后的历史同步恢复。以上机制不保证主机也未保存的消息可恢复。


## 工作区和账户额度

工作区入口在上下文到达前也能打开。左边保留会话标题，右侧按本轮耗时、Git 分支和文件改动数、目录名、文件夹图标的顺序选择摘要。仅计时文本按秒更新。有额外信息时第一次点击展示目录和分支，第二次点击打开工作区详情，无额外信息时点击直接打开详情。第二行只显示与主行不同的分支或编辑器状态，空行省略。只有进入详情才获取完整差异。展开和收起用 220 毫秒尺寸动画，5 秒无操作后收起，按压和打开更多菜单时暂停，采用系统无障碍建议时长。切换会话重置展开状态。

外层保留 48 dp 触摸高度，按压只改变内层按钮背景。轻量查询复用在途的完整查询，迟到的旧会话响应不能覆盖当前界面。

新建面板在前台时立即读快照，约 3 秒和 13 秒后再读取异步结果，约 65 秒一轮。手动刷新重新开始这组读取，仍遵守 Bridge 缓存和退避。支持额度的 RPC 聊天仅查询当前会话配置，首次延迟 5 秒，后续间隔 65 秒，配置推送可提前更新。关闭页面或退到后台停止定时请求。

Pi、OMP 聊天页按会话配置整份替换额度，不读取或覆盖新建页汇总。Pi 仅在活动 RPC 会话查询，OMP 在新建页显示可归属的供应商汇总。切换模型清除旧套餐，不将缺失的窗口解释为零余量。

新建列表和 /quota 面板共用 40 × 16 dp 的占位区域。可查询且尚无数据时显示 2 dp 的动态细线，查询结束仍缺失时显示短横线。已有有效观测在刷新期间保留。真实耗尽显示剩余 0%，套餐独立显示，未安装保留原提示。服务明确返回未订阅时才展示该状态。普通工具查询失败不清空最近快照，带时间戳的数据超过 3 分钟停止展示，保留原始时间戳以防旧响应覆盖。后续更新可恢复套餐和额度。

## 会话权限

新连接通过 native_access_v1 确认 Bridge 能够验证权限。若配置先到达，只暂存权限字段，收到握手再恢复显示。RPC 会话识别与权限列表独立。空列表保留模型和思考强度入口，OMP 显示启动权限，其余显示由 Agent 管理。

正在执行、压缩、等待回答或切换权限期间禁用选择。完全访问需要二次确认。切换不预选，拒绝或空回执时重新获取服务端配置。离开会话取消等待并忽略旧回复。生效范围是当前原生进程后续输入，重启或恢复时重新读取。

## 聊天附件预览与传输预算

- Android 0.3.15 附件优先显示相邻的多附件编号标题或 Markdown 嵌入说明。说明缺失时沿用文件名，普通章节标题保留在正文。图片、视频共用半透明底栏，文档操作在预览下方，音频和普通文件复用卡片标题。保存和分享使用原名。
- 视频卡片至少 10% 可见持续 240 毫秒后才请求封面。优先复用已有缩略图或本地文件，无封面时仅自动缓存已知大小且不超过 1 MiB 的视频。大文件和大小未知的远端视频等待点击。列表和播放器共用串行封面解码，Android 8.1 以上按 960 像素边界缩放首帧。
- Android 0.3.14 在实时和历史共用的消息分组阶段按 Markdown 嵌入位置排列附件。仅匹配同一条助手消息中的媒体，完整路径优先，相对路径需唯一匹配。首次匹配放置卡片，重复标记不重复展示。没有卡片的标记保留原有文字或链接，普通链接和代码示例不参与定位。原始消息不变。
- 普通下载链接由用户点击。助手发出的附件走现有 MediaPart、GetMedia，实时和历史共用同一个文件版本标识。App 的本地缓存按 Bridge 与媒体标识区分。
- Android 0.3.13 在卡片至少 5% 可见并停留 160 毫秒后才请求图片或不超过 512 KiB 的文档。大文档点按加载，用户手动点开不受自动预览等待时间限制。HTML 和 SVG 内联快照串行生成，滚动列表不常驻多个 WebView。
- MediaRepository 同时处理至多 3 个文件，共享 4 个 GetMedia 分片名额，首块也计入。分片使用固定数量的协程取下一个偏移，保留断点记录、摘要校验和同一附件的缓存复用。手机明确保存和应用内预览分别走公开存储、内部缓存。

### 从下载记录安装 APK

安装需手动点击，优先通过 FileProvider 临时授权读取完整缓存，缓存失效时检查公共副本。下载记录和详情面板均可重新下载安装包。

### 用户上传附件

待确认、实时和只读历史消息使用相同的气泡组件。用户消息末尾独立成段的上传引用按相对路径匹配媒体卡片。旧缓存只有正文、预览失败或文件超出预览限制时，显示可点击的文件名。原始引用仍随消息发送并保存在历史中。浏览历史无需恢复进程。

### 对话时间

按手机本地时区在已加载首条消息、跨天或间隔至少 30 分钟的下一轮上方居中显示时间。比较上一轮末条和当前轮首条，缺失当前时间或时间倒退时跳过。时间标签与消息共用列表项，不改变搜索、引用跳转和分页位置。

## 0.3.19 历史会话树

Room 7 缓存 parentId、relation、resumable。升级后旧行先按只读展示，下一次成功刷新更新能力。历史页仍请求首批 100 条，在已加载且可见的记录中按 Bridge、工具和编号寻找上级。在线或已归档的来源不重新插入历史树，缺失来源时单独显示并保留来源标识。搜索仅展开命中路径，清空搜索恢复手动展开状态。展开树不额外请求正文。

子任务预览可以查看上级，不能单独恢复。Fork 预览可点来源，恢复按钮由 Bridge 的恢复能力决定。已在线的会话优先进入现有实例。来源导航复用栈中的会话，防止循环跳转累积页面。

## 0.3.21 关联会话弹层

历史页沿用 0.3.19 的来源字段与只读规则。主列表仅列出每组的入口，标签数量按可见入口计算。点标题预览当前记录，右侧数量统计当前已加载、可见的所有后代。点数量打开底部弹层，分区显示 Fork 和只读子任务，跨层记录保留直接来源。长按管理、侧滑移除和摘要操作沿用历史行的行为。置顶关联项会提升整组的位置。

搜索有输入时平铺匹配结果。若来源在线、归档或未加载，关联项仍独立显示。所有聚合在本地完成，打开弹层不请求会话正文。

## 0.3.22 长会话和附件

本地 SQLite 继续由 Room 管理，表版本 7。TranscriptWindow 从书签或尾部按 100 条定位到完整用户轮次，在后台观察该点以后的消息。先展开本地缓存，再请求远端历史。全文搜索、附件全集和跨窗口引用按需扩大读取范围。极长单轮、很早的书签和全量搜索仍可能读取大量消息。

AttachmentIndex 复用未改动轮次的附件。TurnDownloads 独立维护下载归属，进度变化无需重扫整条对话。图片解码并行上限 2，视频封面上限 1，PDF 首屏缩略图限制输入大小。下载进度通知节流，完成状态独立处理。缩略图异步加载，UI 测试先等缩略图可用再点开。

连接后只有上下文不齐时才进行有界补查，间隔为 700、1500、1500 毫秒。切换会话或模型后丢弃旧结果，补查只填上下文，避免还原过时的执行状态。无可靠容量时仅显示已知 token 数。

图标由 ToolIcon 统一展示，来源为 [Lobe Icons](https://github.com/lobehub/lobe-icons) 的 @lobehub/icons-static-svg 1.107.0。codex-color、devin-color、claude-color 保留嵌入颜色，openai、opencode、pi、grok、antigravity 使用随主题变化的单色版本。转换时拆开 SVG 省略分隔符的弧线参数，保留原填充方式。矢量图放在 res/drawable，许可随包放在 assets/licenses/lobe-icons.txt。OMP、Shell 和未知工具保留本地回退图。修改后用 AppUiTest 验证每个品牌能在 Compose 加载。

## 0.3.23 首段延迟

普通空闲轮次在发送时记录单调时间，收到新用户序号后再匹配草稿轮次。用户消息及第一条直接提交的回复可跳过常规批写等待，仍从同一队列按序出队。活动草稿的后续合并间隔为 16 毫秒。首段、状态变化与终态直接处理。

诊断记录 output.first 的 waitMs 包含发送、模型等待、传输和本地接收处理。流式行进入 Compose 后用 output.frame 记录到下一帧回调的 frameMs 和总耗时 totalMs。每轮最多采样一次，超过 5 秒的帧回调舍弃。回调不能证明屏幕已实际绘制，也不能用于推算纯网络延迟。两个记录均不含正文。

## 0.3.24 ACP 追加输入的位置

Agy、OpenCode、Devin 和 Grok 正在执行时，追加输入先留在当前轮之后并标记为排队中。标记反映手机端等待用户消息回显的状态，不代表 Agent 已开始执行。当前轮的实时思考继续附着在原助手行。没有助手行时在队列前预留独立输出位置，收到新一轮的草稿时检查用户序号，避免并入旧助手行。手动展开的实时思考提交到同一位置后沿用展开状态。

同一批排队消息按顺序匹配。已经确认的用户序号成为后续排队消息的新下界。排队输入不使用合并回执和按时间兜底的模糊确认。非排队输入仍使用原有的定位与匹配规则。

### 文件打开与预览

普通文件链接保留为链接，显式投递保留为卡片。链接优先复用本地副本，附件和下载记录按扩展名和 MIME 选择同一组查看器。完整的 Markdown、HTML、SVG、JSON、CSV 和 TSV 在工作区查看器中也默认展示预览。复制和源码始终使用原文。已下载的文件通过内容 URI 读取，另存为、分享和打开方式放在预览菜单。APK 继续使用安装流程。

聊天文档自动预取要求可见且不超过 512 KiB。打开本地文本最多读取 2 MiB 加一个判界字节。结构化排版最多处理 256 Ki 个字符，表格最多 12000 个单元格、64 列，JSON 最多 40 层。超限或无法解析时保留原文。PDF 按页渲染，图片降采样，HTML 与 SVG 维持离线限制。
