# sidekick 远程同步设计文档（总纲）

> sidekick 远程同步（手机 App 远程查看和操作本地 AI CLI 会话）的唯一权威总纲。
> 所有实现者（人或 AI）以本文档 + `app/server/proto/sidekick/v1/remote.proto` 为准。
> 若实现中发现与现实的冲突，**先核实真实状态，再回来更新文档**，不要静默偏离。
>
> 状态：P0–P5 已实现并完成单元测试 / in-process e2e 验证（`make e2e` 实时 docker-compose 与真机手工 9 项联调待在目标环境实测），P6 待后续推进。
>
> 子文档（实现细节必读）：
> - **`remote-sync-server.md`** — Go relay + bridge 的技术栈、provider 存储格式、部署、验收
> - **`remote-sync-android.md`** — Kotlin/Compose App 的技术栈、UI 规格、Noise 选型、验收

## 目录

- [1. 目标与范围](#1-目标与范围)
- [2. 总体架构](#2-总体架构)
- [3. 威胁模型与安全设计](#3-威胁模型与安全设计)
- [4. 仓库布局](#4-仓库布局)
- [5. 协议](#5-协议)
- [6. 分阶段实施计划](#6-分阶段实施计划)
- [7. 全局开发规约](#7-全局开发规约)
- [附录 A：关键术语](#附录-a关键术语)
- [附录 B：决策记录](#附录-b决策记录)

---

## 1. 目标与范围

用户在手机上通过 Android App：

1. 查看本地（Neovim + sidekick.nvim 管理的）AI CLI agent 会话列表与历史对话；
2. 默认以统一聊天视图实时同步会话输出，同时支持一键切换原生 VT100 Terminal 映射（`STREAM_PTY` 真 PTY 字节流 + `termlib`/`libvterm` 单元格渲染、智能防冲突列宽同步、RPC→tmux 热切与独立工作区 Shell 终端）；
3. 在手机端输入文本/按键，驱动本地 agent；
4. 在手机上新建会话、恢复历史会话。

中转服务器是用户自建的公网服务器，只做路由与账号系统，**不能读到对话内容**。

### 范围约束（已定）

- **必须开启 `cli.mux.enabled`**：会话跑在 tmux/zellij 里，Neovim 关闭后仍存活。
  不开 mux 的 Neovim job 会话**不支持远程**（v1，后续可再议）。
- 首批 provider（sidekick tool 名）：`devin`、`antigravity`（agy）、`codex`、`claude`、`pi`。
- 平台：Linux 桌面（bridge），Android（Kotlin + Jetpack Compose）。
- 登录：GitHub OAuth + TOTP 两步验证（无邮箱密码、无 SMTP）。
- 中继：Go + **Gin**，SQLite（`modernc.org/sqlite`），Docker Compose + Caddy 部署。

## 2. 总体架构

```
┌──────────────┐  HTTPS   ┌───────────────┐  WSS(主动外连)  ┌──────────────────────┐
│ Android App  │◄────────►│  sidekick-    │◄───────────────►│  sidekick-bridge     │
│ (Kotlin/     │  OAuth/  │  relay        │  E2E 密文帧      │  (本地 Go 守护进程)   │
│  Compose)    │  REST    │  (公网, Go)   │                 │                      │
└──────┬───────┘          │               │                 │  ┌─ mux 层 (tmux/    │
       │                  │  · 账号/设备   │                 │  │   zellij)         │
       │  WSS + Noise E2E │  · 配对路由    │                 │  ├─ state/history    │
       └─────────────────►│  · 不存内容    │                 │  ├─ launch 助手      │
          密文             └───────────────┘                 │  └─ audit/白名单    │
                                                          └──────────────────────┘
                                          sidekick.nvim 插件:
                                          · `cli.mux.enabled` 会话脱离 nvim 存活
                                          · `Util.set_state` 持久化会话元数据
                                          · `sk/cli/remote.lua` launch 助手（P1 新增）
```

三层信道（自外而内）：

| 层 | 端点 | 内容 |
|---|---|---|
| L1 传输 | App ↔ relay / bridge ↔ relay | WSS（TLS）。两端都**主动外连**，本地不开监听端口 |
| L2 Noise | phone ↔ bridge（经 relay 转发） | Noise 握手 + 加密 transport message；relay 只见密文 |
| L3 应用 | `Frame`（protobuf） | 请求/响应/事件，见 [§5](#5-协议) |

relay 路由规则：**同账号下** `kind=phone` ↔ `kind=bridge` 的 device，按目标 device_id 转发；
relay 只解析设备握手协议（device_id、账号归属），不解析 L2/L3。

## 3. 威胁模型与安全设计

**核心原则：手机上能操作的 agent = 能在你电脑上执行任意命令。** 因此假设：

- 攻击者控制公网 relay 服务器（包括数据库、转发逻辑）；
- 攻击者盗取了用户 GitHub 账号；
- 攻击者截获 QR 配对码图片。

### 3.1 账号系统（relay 侧，细节 → server 文档 §5）

- GitHub OAuth + `GITHUB_ALLOWED_LOGINS` 白名单；可选 `REQUIRE_TOTP`。
- TOTP 两步：OAuth 成功 → `mfa_ticket` → TOTP → tokens；recovery codes 一次性。
- access token 短期 JWT（Ed25519）；refresh token 长期、库只存哈希、家族旋转、可吊销。
- 设备（phone/bridge）可吊销；吊销立即断 WSS。
- 登录/配对接口按 IP + 账号限流；`audit_events` 记登录、配对、吊销事件。

### 3.2 设备配对与 E2E（phone ↔ bridge，协议级约定）

**设备是一等身份**：bridge 与 phone 都必须是 `devices` 表中的注册设备（`device_id` +
`kind` + `pubkey`）才能配对或连接。配对是唯一一次"带外"信任建立：

0. **首次使用先登录标识设备**：bridge 执行 `sidekick-bridge login`（CLI 设备授权流，
   浏览器批准）→ 注册 `kind=bridge` 设备得 `device_id`；phone App 首次登录后同样
   `POST /devices` 注册 `kind=phone` 设备。未完成 login 的 bridge 无法 enroll/serve。
1. bridge 本地生成 X25519 静态密钥对 `S_b`（`identity.key`，0600）。
2. bridge `enroll`（带设备凭证）：relay 建 enrollment 绑到该 `device_id`，
   得 `enroll_id` + 6 位人读码 + `poll_token`。
3. bridge 终端打印 QR，JSON 载荷：
   `{"v":1,"relay":"wss://…","eid":"…","pk":"<S_b.pub b64>","psk":"<一次性 psk b64>"}`。
   **`psk` 由 bridge 本地生成，从不发送给 relay。**
4. App 扫码（或手输 6 位码）→ 已登录 → approve → 绑定账号。
5. 首次 Noise 握手：**`Noise_XXpsk3_25519_ChaChaPoly_BLAKE2s`**；成功后双方 pin 对方静态公钥。
6. 之后每次连接：**`Noise_KK_25519_ChaChaPoly_BLAKE2s`**；psk 只用一次即弃。

设计意图：

- relay 完全恶意也无法伪造 handshake（没有 psk、没有静态私钥）；
- QR 泄露 ≠ 沦陷：psk 一次性、enroll 过期失效；
- GitHub 账号被盗 ≠ 内容泄露：token 只决定"能不能连"，Noise pin 决定"连上的是不是你的
  bridge"；未 pin 过的新设备直接被 KK 拒绝。

### 3.3 bridge 本地安全（细节 → server 文档 §3）

- `workspaces` 白名单：`start/input` 的 cwd 必须 `EvalSymlinks` 后落在白名单目录内。
- `tools` 白名单；`audit.jsonl` 记每次远程动作（只记 hash+长度，不记明文）。
- 本地 `sidekick-bridge stop` / `systemctl --user stop` 立即断连。

### 3.4 L2 载荷分片格式（两端实现必须一致）

Noise transport message 上限约 64KiB，屏幕快照/大消息必须分片：

```
+--------+-------------------+------------------------+
| u48    | u8 flags          | u16 chunk_len          |  chunk payload ...
| msg_id | bit0 = LAST       |                        |
+--------+-------------------+------------------------+
```

- `msg_id`：同一 L3 Frame 的分片共用，48-bit 计数器；
- `chunk_len` ≤ 60000；单 Frame 重组上限 **8 MiB**；
- `LAST=1` 的 chunk 到达后按 `msg_id` 重组出完整 protobuf bytes 再 `Unmarshal`。

### 3.5 媒体传输协议（图片 / 视频 / 音频，E2E 加密设计方案）

- **核心约束**：
  - **Relay 零信任**：relay 不得看到媒体明文、原始文件名或 MIME 类型；
  - **单帧与阻塞控制**：L3 Frame 重组上限 8 MiB，因此高清视频/长音频不能塞入单个 protobuf Frame，也不能阻塞低延迟的 `STREAM_SCREEN` / `Input` / `Ctrl-C` 控制流（防队头阻塞 HoL blocking）；
  - **弱网断点续传**：移动端上传/下载大图或视频需支持分块校验与断点续传。

- **双通道分级传输架构（Tier A / Tier B）**：
  1. **Tier A — 小媒体与缩略图直传（图片 ≤ 6 MiB；音视频 / APK ≤ 48 MiB：截图、语音消息、短视频）**
     - 直接复用现有 Noise WSS 加密隧道；
     - 通过低优先级流式分片 RPC 发送（每片 256 KiB，大二进制放宽到 1 MiB；下载管线并发 `window = 4`），`Input` / `Keys` / `Screen` 帧优先插队调度；
     - 无需依赖 Relay 对象存储，覆盖绝大多数截图与语音消息场景。
  2. **Tier B — 大媒体流式加密 Blob + Noise 指针（> 48 MiB，上限 100 MiB：高清视频、长录屏、无损音频）**
     - **客户端流式 AEAD 加密**：发送端生成随机 256-bit `content_key` 与 `nonce_base`，按 **256 KiB** 分块进行 `XChaCha20-Poly1305`（或 `AES-256-GCM`）加密，AAD 绑定 `blob_id || chunk_idx || is_final` 防重排或截断攻击；
     - **Relay 密文临时中转**：发送端带 JWT 调用 `PUT /blobs/:id` 上传**纯密文**（支持 HTTP `Range` / 分片断点续传，TTL 1 小时或双方确认消费后立即删除，配单对象 ≤ 100 MiB 与单用户配额）；
     - **Noise 指针帧交换**：发送端通过 Noise E2E 发送轻量 `MediaPart` / `SendMediaRequest` 指针（含 `blob_id`、`content_key`、`sha256_plain`、`sha256_cipher`、`mime_type`、`size_bytes`、`width/height`、`duration_ms`、`filename` 以及 ≤ 24 KiB 的 WebP 内联缩略图）；
     - **接收端流式解密**：凭 JWT 拉取密文后边下边解密落盘并校验 `sha256_plain`，避免大文件整块驻留内存。

- **编解码、隐私与 Bridge CLI 适配策略**：
  - **图片**：最大 6 MiB（`MaxInlineMediaBytes`）；内联缩略图 ≤ 24 KiB（`MaxThumbnailBytes`）/ 320px（`ThumbnailMaxDim`，PNG 优先，退化 JPEG q78）。默认剥离 EXIF/GPS 隐私元数据，按最长边 2048px 转码压缩为 WebP/JPEG（可选原图开关）。
  - **音频**：移动端语音默认录制 Opus/M4A 32–48 kbps 单声道（~250 KiB/min，绝大部分可走 Tier A）；Android 侧展示波形与播放控制，Bridge 侧可按需调用本地 STT 转写喂给仅支持文本的 CLI；
  - **视频**：默认限制/转码 720p/1080p MP4（`faststart`），提取首帧缩略图与时长；大文件走 Tier B，若目标 CLI 不直接支持视频输入，Bridge 可按关键帧抽帧供多模态模型读取；
  - **Bridge 落盘安全**：解码后的附件仅写入当前会话工作区隔离目录 `<workspace>/.sidekick/attachments/<sha256前12位>_<sanitized_name>`，严格校验 `EvalSymlinks` 不越界后，再把路径安全引用给 CLI。

- **同机 Agent 工作移交（Handover）**：
  - `remote.proto` 新增 `HandoverSessionRequest` / `HandoverSessionResponse`：支持从当前会话移交给同台 Bridge 上的其他 Agent（自动新建同目录会话）或注入到同机另一运行中会话；Bridge 校验工作区与目标工具白名单后，默认写入来源/目标必要元信息（`source_agent`、`source_session_id`、`source_conversation_id`、`target_agent`、`target_session_id`、`workspace`）与用户交接说明，并在可选开关开启时附带最近对话或终端屏幕摘要注入目标会话，手机端随即可直接切换进入目标会话查看进度。

- **已实现（Tier A 双向图片/音频/视频零 Relay 存储端到端传输）与后续 Tier B 大文件扩展**：
  - 已在 `remote.proto` 落地 `MediaKind`、`MediaPart`、`Part.media`、`GetMediaRequest`、`GetMediaResponse`、`UploadMediaRequest`、`UploadMediaResponse`；
  - Bridge 侧 (`internal/bridge/media.go`, `media_upload.go`) 支持提取 Codex/Claude/工作区 Markdown/路径的图片、音频与视频（严格 `EvalSymlinks` 白名单校验），图片生成 `≤ 24 KiB`（320px）内联缩略图，音频/视频/APK 直接磁盘 `ReadAt` 按 256 KiB 分块流式响应 `GetMedia`（单块上限 1 MiB，整文件最高 48 MiB / `MaxStreamMediaBytes`）；手机端分块上传走 `UploadMedia`（最高 16 MiB / `MaxUploadMediaBytes`），校验 `sha256_plain` 后原子写入 `<cwd>/.sidekick/attachments/<sha12>_<sanitized_name>` 并自动生成 `.gitignore`，全程密文透传 Relay、不在 Relay 落盘；
  - Android 侧通过 `BitmapFactory`、`MediaPlayer` 与原生 `VideoView` 在聊天界面支持缩略图与双指缩放灯箱、内联音频播放条（真实波形进度 + 计时）及全屏视频播放弹窗，选中图片/视频/音频附件后分块加密上传并附带 `@rel_path` 引用发送给会话；
  - 待落地（P6 后续扩展）：Relay 加密 Blob（`BlobPointer`、>48 MiB 超大视频断点续传）及服务端可选转码/STT。

## 4. 仓库布局

```
sidekick.nvim/                       主仓库（nvim 插件 + 文档）
├── app/
│   ├── docs/
│   │   ├── remote-sync-design.md    ← 本文档（总纲）
│   │   ├── remote-sync-server.md    ← Go 技术栈子文档
│   │   └── remote-sync-android.md   ← Android 技术栈子文档
│   ├── android/                     submodule → DDGRCF/sidekick.android
│   └── server/                      submodule → DDGRCF/sidekick.server
│       ├── proto/sidekick/v1/remote.proto   ← L3 协议（权威）
│       └── …                            （详细布局见 server 文档 §2）
├── lua/sidekick/cli/ …              nvim 插件（已有）
└── sk/cli/remote.lua                P1 新增：launch 助手入口
```

## 5. 协议

权威定义：`app/server/proto/sidekick/v1/remote.proto`（实现者直接读它，此处只列语义要点）。

- **Frame**：`version` + `id`（发送方单调递增；0 = 事件）+ `reply_to` + `oneof body`；
  响应带 `reply_to`；`id` 不回绕。
- **Hello**：加密通道建立后双方互发；`capabilities`/`tools`/`workspaces` 决定 UI 能力
  （v1 曾约定 `structured_history=false` 的 tool 不显示 Chat 视图；现已统一为 Chat 单视图，无 Tab 切换）。
- **Session.id = mux session 名 = sidekick sid**：`"<tool> <sha256(cwd) 前缀>[ <iid>]"`，
  与 Lua 端逐字节一致（`internal/sid` 有 nvim 生成的测试向量）。
  **远程新建会话必须按此命名**，否则电脑端无法识别/attach。
- **Conversation**：`{id, provider, resumable}`；provider 私有字段（文件路径）**绝不离开 bridge**。
- **Message**：`seq` 从 1 起按主链单调；`parts` ∈ `text`/`thinking`/`tool_call`/`tool_result`/`media`/`system_event`；当 provider 原位追加或更新同一 `seq` 内容（如 `SystemEventPart` 从 `compact_started` 更新为 `compact_completed`）时可重推同 `seq` 增量事件。
- **StreamingDraft**（`SessionEvent.draft`，tag 15）：在 structured `Message` 落盘/提交前，由 bridge 从实时 PTY 输出提取纯净增量回答推送给 Chat 视图实现逐字流式展示；structured turn 提交或回到空闲提示符后下发 `active=false` 自动无缝切换为持久消息。
- **reset**：provider 改写历史（压缩/分叉）时置 `reset`；客户端从 `after_seq=0` 重拉，在请求成功且本地尾部没有变化后通过事务替换旧缓存。
- **Screen**：v1 全量快照（`capture-pane -e` ANSI）+ 单调 `revision`；不做 diff。
- **InputRequest**：`text` 原样粘贴不解释成按键；按键只走 `KeysRequest` 枚举。
- **BtwQueryRequest / CompactSessionRequest**：`/btw` 旁白追问与 `/compact` 上下文压缩拥有独立 RPC（tag 74–77）：`BtwQuery` 不写入主对话历史、不阻塞主会话串行队列、支持带引用摘录与多轮旁白历史并在 RPC/PTY/历史会话间通用；`CompactSession` 触发上下文压缩并在时间线通过 `SystemEventPart` 汇报进展与结果。
- **Error**：统一 `Error{code,message}`，不带堆栈。

### 协议演进规则

- `proto3`：只准新增 optional 字段/新 message/新 enum 值；**禁止改字段号、改类型、删字段**；
- `PROTOCOL_VERSION` 只在破坏性升级时递增；
- Android 侧 `proto/` 是从 server 同步的拷贝，`sync-proto.sh` 用 SHA-256 校验一致。

## 6. 分阶段实施计划

实现要点与验收清单全部在子文档（server 文档 §3-§8；android 文档 §3-§9）。此处只列目标与完成定义。

| 阶段 | 目标 | 完成定义（验收细节见子文档） |
|---|---|---|
| **P0** ✅ | 协议 + Go 骨架 | `remote.proto`、`internal/sid`（nvim 真实向量）、`internal/state`、CI 绿 |
| **P1** ✅ | bridge mux 层 + launch 助手 + audit + 本地 ctl | `sk/cli/remote.lua`、`internal/{config,audit,mux,launch}`、`bridge ctl` |
| **P2** ✅ | 结构化历史（codex/claude/pi/devin/antigravity） | 五大 provider `Messages` 解析 + fixture 校验、fsnotify+poll watch、reset 处理 |
| **P3** ✅ | relay 账号系统（Gin） | 登录/TOTP/token 旋转与重放吊销/设备表/GitHub OAuth/RFC 8628 device flow/admin 全链路 + 单测 |
| **P4** ✅ | relay WSS 路由 + 配对 + Noise E2E + 重连 | `internal/noise`（XXpsk3/KK + L2 9B 分片）、`relayhub`、`relayclient`、`bridge serve`、in-process `e2etest`、`deploy/` |
| **P5** ✅ | Android App（登录/配对/会话/统一 Chat 单视图/输入） | `core:{protocol,noise,ansi,store,relay,llm}` + `:app` 源码/单测/Compose UI test + `assembleDebug` APK |
| **P6** 🚧 | 推送、nvim 联动、媒体完善 | 已完成：回合完成 / 审批提问通知与内联回复、端侧 LLM（智能标题 / 会话摘要 / 工作站简报）、媒体 Tier A 双向传输、工作区文件浏览与查看；待完成：远程推送（FCM / ntfy）、Tier B 加密 Blob。细节见子文档「后续」章节 |

依赖关系：P1/P2 可并行（都纯本地）；P3/P4 顺序；P5 依赖 P4（需真实 E2E 通道联调，
但 UI/协议层可用 fake relay 先行开发）；P6 任意顺序。

## 7. 全局开发规约

- **先读后写**：动手前 grep/read 相关代码核实现状，不猜 API 行为。
- **协议只增不减**：proto 字段号不可改；破坏性变化升 `PROTOCOL_VERSION` 并同步三端 + 本文档。
- **安全优先**：新"远程执行"能力必须在 §3 边界内；新依赖 release ≥7 天、钉版本。
- **Lua 单一事实来源**：tool 命令、sid 命名、state 写盘都在 nvim 侧；Go 只读副本或调 nvim。
- **不入库 secret**：`relay.toml`、`.env`、QR 截图、真实会话数据不进 git。
- 每阶段完成 → 更新本文档状态行 + 子文档验收清单勾选。
- commit 风格：`feat|fix|chore|docs(remote|bridge|relay|proto|android): ...`。

## 8. 运行时可靠性与并发架构（第二轮架构改造）

针对线上暴露的 Timeout、重复会话、串话问题，本轮在四个层面做了架构性修复。

### 8.1 Noise 写入串行化（desync 根因修复）

Noise transport 是有序 AEAD 流：nonce 在加密时单调分配，密文必须以相同顺序到达对端。
原实现中 `EncryptFrame` 在会话锁内分配 nonce，但 websocket 写出在锁外——并发的
`SendFrame`（RPC 响应 + 流式事件 + 媒体分片）会使 chunk 乱序上线，永久损坏流并迫使重连。
现两端（Go `relayclient` 与 Android `RelaySocketManager`）都以专用写锁将「加密 + 写出」
合并为一个原子区段，保证 nonce 顺序 == 线上顺序。relay 转发层本身按连接串行转发，不引入乱序。

### 8.2 bridge Frame 并发分发

bridge 原先把同一手机连接上的所有帧在 read loop 里串行处理：一个慢请求（resume、history
扫描）会阻塞后续全部输入与订阅，是手机端随机 RPC timeout 的核心原因。现解密仍保持串行
（nonce 有序性要求），解密后的帧按 ordering key 分发：

- 会话操作帧：`sess\x00<session_id>` —— 同会话保序、跨会话并发；
- `StartSession`：按目标 `(tool, cwd, resume_conv)` 保序（与幂等键对齐）；
- `UploadMedia`：按 `upload_id` 保序（offset/data/eof 分片必须有序）；
- Hello/ListSessions/GetMessages 等无 key 帧：完全并发。
- 手机确认会话 ID 且本地无历史时，为消息订阅设置 `SubscribeRequest.initial_tail_limit=40`。RPC 运行时在同一把锁内截取最近一页并接续实时事件，旧消息由 `GetMessages` 向上翻页。游标非零、检测到缺口或待处理压缩事件时保留完整增量。手机和 Neovim 统一使用 SubscribeWindow，窗口为零时回放完整增量。通知订阅仅入队状态和生命周期数据。
- 手机通过现有连接发送 `ListSessionsRequest(quotas_only=true)` 时，Bridge 跳过会话枚举，仅返回 `tool_quotas`。会话和新建面板可见时短间隔补取预热结果，随后每 45 秒查询一次，退到后台即停止。按工作站和工具名合并，较旧的 `updated_unix_ms` 不覆盖新值。

终端订阅等待明确的 conversation_id，同目录其他对话的更新时间不参与绑定。审批按 request_id 和下发的选项 ID 校验，未知选择不会消费请求。

处理器内嵌 panic recovery，异常以 Error 帧回应而不拖垮分发循环。

### 8.3 操作幂等（operation registry）

客户端 RPC 超时后重试是常态，Start/Resume/OpenInNvim/Handover 这类变更操作必须幂等。
采用**语义键**而非客户端 operation id：服务器从请求参数推导操作的逻辑身份
（如 `start-resume\x00<tool>\x00<cwd>\x00<conv>`）。

- in-flight 共享：并发相同键只执行一次，其余调用者等待同一结果；
- 成功结果按 TTL 缓存（resume 2min，OpenInNvim 2min），失败不缓存；
- `OpenInNvim` 的 `Opened=false`（如 nvim 未运行）只共享 in-flight、不缓存——
  否则用户打开 nvim 后重试仍拿到缓存的失败；
- 会话终止时按 session id 使缓存失效。

### 8.4 conversation ownership（实时派生，非 lease 表）

同一 conversation 可能同时存在 mux 窗口、RPC runtime、history 记录等多个载体。
曾考虑存储式 lease 表，但 lease 会过期、需续期，过期即重现重复 resume——
故采用**决策时实时扫描**的所有权解析（`findConversationOwner`）：

1. RPC runtime：agent 握手时自报的 conversation id（最强权威）；
2. mux 会话：仅经 nvim 持久化 state 的 conversation 绑定匹配，绝不按活跃度猜测
   （猜测正是此前串话的根因）。

`StartSessionRequest.attach_existing`（proto 新增字段）控制行为：手机端普通 resume
置 true——若会话已有任意后端的存活属主则直接挂载而非重复启动；takeover 流程故意置 false，
以强制并行启动新的 RPC runtime。此前 runtime 层与 nvim mux 层的 resume 去重也已补齐
（in-flight 跟踪、父会话识别、强制发现刷新）。

### 8.5 peer offline 快速失败

relay 对不在线对端立即回 `{error:"peer_offline"}`；Android 现解析该控制帧并使所有
inflight RPC 立即失败（而非傻等 60s 超时），同时标记 bridge offline 让 UI 停止提供操作，
并清理 pending 握手。relay 的 ping/pong 等待与数据写出已拆分为独立 goroutine——
手机短暂卡顿不再阻塞已排队数据最长 25s。

### 8.6 history 内存模型（已分析，重写延后）

**现状**：resume 时将 canonical history 全量分页读入内存，live 消息接续 canonical seq。
手机端回填依赖 `GetMessages` 分页入本地 Room DB（不依赖订阅重放）。

**已知限制**：长会话 resume 启动成本与内存随历史线性增长。

**延后原因**：正确重写需要 5 个 provider parser 的 seq 索引化（支持按范围/倒序读取），
而廉价方案（内存封顶+淘汰）存在真实数据丢失风险——devin 的 canonical history 是 SQLite
且 flush 时机不明，淘汰窗口可能先于文件镜像丢消息。在缺乏症状的成长期不引入此风险。

**未来重写方案草图**：parser 层增加 `Count/LastSeq` 与范围读取；runtime 内存只保存
live 增量（以 canonical last seq 为 seq 起点）；`GetMessages` 按 floor 路由——
`after_seq` 低于内存下界走文件分页，否则走内存 tail；订阅重放遇到低于下界的 afterSeq
时发 reset 让客户端走文件回填。

## 附录 A：关键术语

- **sid**：sidekick session id = mux session 名，`"<tool> <hash>[ <iid>]"`。
- **conversation**：provider 原生会话 id（如 codex `session_meta.id`、devin `sessions.id`）。
- **structured vs terminal plane**：结构化消息流 vs 终端 ANSI 抓屏流。
- **enroll / pairing**：bridge 向 relay 注册；phone↔bridge 建 Noise pin。
- **reset**：provider 改写历史 → 客户端清缓存重拉。

## 附录 B：决策记录

| 决策 | 理由 |
|---|---|
| 独立 Go bridge，而非 nvim 内置 | nvim 可能未开；无原生 WS/加密；长连接占编辑器线程 |
| mux-only | Neovim job 会话 nvim 关了就没法操作；mux 会话可脱 nvim 存活 |
| 两端主动外连 relay | 本地不开端口，NAT/防火墙无感 |
| Noise E2E + psk 配对 | relay 完全恶意也读不到内容；psk 一次性防 MITM |
| GitHub OAuth + TOTP | 用户指定；免维护密码体系；白名单控制注册 |
| relay HTTP 用 Gin | 用户指定；中间件生态贴合登录与管理端点 |
| SQLite | 单机部署最简单；个人规模足够 |
| `nvim -l` launch 助手 | tool `cmd`/`env`/`mux_focus` 可被用户配置覆盖，Go 不复制 |
| v1 Screen 全量快照 | 增量 diff 复杂收益小；后续再优化 |
| agy 结构化支持 | 已基于 `conversation_summaries.db` + `brain/<uuid>/.system_generated/logs/transcript.jsonl` 完成结构化解析 |

## 9. 重复会话事故与所有权根治（2025-11-29 夜）

### 9.1 事故现场

2025-11-29 22:20 用户机器重启后，同一 devin conversation（59bb842411d…）被重复打开：
tmux 单会话内挤了 4 个 devin 进程 + zsh 里 1 个；手机端订阅了同一 conversation 的
两个不同 mux 封装。症状：chat 输入无反应（注入到了用户没在看的实例）、两端反馈慢、
重复对话多轮修不好。

### 9.2 根因

此前多轮修复覆盖的是 RPC 路径 ownership/attach_existing 与 nvim 单进程 `_opening` 锁，
但 `_opening` 锁是单进程的（多个 nvim 实例互不知情），**mux 入口（nvim 终端内打开会话）
完全没有跨进程防护**。重启杀掉 zellij 后重开会话时所有防重复机制失效。

### 9.3 根治四步

1. **mux 入口跨进程文件锁**：nvim 打开会话时按 conversation id 抢 flock
   （state dir 锁文件），抢不到则 attach 已有实例而非新开。
2. **bridge 聚合去重 + 输入路由校正**：同一 conversation 多个 mux 封装只暴露属主那个，
   输入固定路由属主。
3. **实时性链路实测调优**：干净单实例环境下逐段测量 终端输出→capture→draft 推送→手机渲染。
   架构已设计：mux 终端输出 120ms 节流捕获（`DefaultScreenIdleMs`），从终端 delta 提取
   文本流作 StreamingDraft 推手机；需同时订阅 STREAM_SCREEN+STREAM_MESSAGES。
   嫌疑点：devin TUI 全屏重绘式渲染导致 delta 提取脏/无效、订阅流组合缺失。
4. **devin SQLite history watch 延迟排查**（WAL flush 时机嫌疑）。

### 9.4 实施记录

**已完成（待部署验证）**：
1. **跨进程 writer flock**（nvim 侧）：`lua/sidekick/cli/writer_lock.lua` — resume 命令在
   `Resume.command` 统一漏斗被 `flock -n <lock> <cmd>` 包装，锁随 agent 进程生命周期；
   `Resume.preflight` 检查锁状态返回 active_writer/writer_unknown。lock 路径
   `<statedir>/writer-locks/<provider>-<sha256hex(convid)>.lock`。
   Go 镜像 `internal/writerlock`（syscall flock 探测，路径方案字节级一致，已实测）。
2. **bridge 去重+路由**：`dedupeConversationSessions`（RPC>attachedLocally>lastActivity），
   `resolveInputTarget` 在 Input/Keys 重路由到属主；startSession attachExisting 时锁 active 早失败。
3. **devin watch 75x 优化**：递归 CTE 链遍历（262行/2MB/2.6ms vs 4594行/53MB/200ms）+
   廉价 probe 变化检测；修复 probe 基线竞态。
4. **mux 打字机 draft**：`prose_tail.go` devin 屏幕正文提取（❭ echo 锚点+页脚切除+◆工具行过滤），
   streamScreen 喂入 ls.onAgentDraft，活动期守卫（无 Thinking 状态行不产出）。

**实证数据**：devin 终端=滚动区+固定页脚（非全屏重绘）；SQLite 只写完整段落（949字符单条）；
loadDevinChain 200ms/轮的 CPU 灾难；devin acp 结构化模式存在（RPC 路径天然流式）。

**已验证并部署**（bridge 已上线运行）：
- flock 竞争实测：同锁竞争者 exit=1 且进程体从未执行；持有期探测 active、退出后 free——内核级单写者成立
- 提取器实测：真实 devin capture fixture（活动期提取状态行、静止期不产出）
- 管线集成测试：渐进终端状态 → draft 递增、重复抑制、committed 关闭 draft 全链路
- 修复 `ownerScore` recency 永不生效 bug（epoch 秒需 31bit，超过 1<<29 钳位；改为 4 秒粒度）
- server 推至 `92cf50d`+，root 推至 `a847a96`；bridge 二进制已重启上线（relay 确认 connected）

**注意**：flock 防护需 nvim 重载插件后生效；修复前已存在的重复 tmux 会话仍在跑——
bridge 侧去重已对手机隐藏非属主并重路由输入，手动清理旧会话可彻底复原。
