# OMS 更新与发布

在主仓库根目录执行。主仓库、app/server、app/android 使用 rust 分支。日常验证、构建和部署统一用 `./scripts/update`。生成签名包不会修改版本、创建标签或对外发布。版本发布才使用 `./scripts/release`。两者与 App 内更新 Agent CLI 的功能各自独立。

## 先验证

没有部署授权时使用 `--build-only`。这个选项跳过 SSH、服务切换和 ADB，仅在本机运行构建及隔离验证。锁定当前仓库，遇到另一个正在运行的 update 即退出。下列命令按需要选一条。

```bash
./scripts/update server --build-only
./scripts/update android --build-only --release
./scripts/update android --build-only --release --focused --offline --previous-apk /path/to/previous.apk
./scripts/update all --build-only --release
bash tests/update.sh
```

- 入口先检查两端 proto 是否一致。任一构建或校验失败，后续部署阶段不会运行。临时空间使用 /tmp。后台任务应收集退出状态和日志。
- 构建开始时运行 `scripts/check-boundaries` 和协议一致性检查。前者按源码检查部分直接依赖，包括 Android 数据层导入界面层、会话控制器依赖 ViewModel、Rust 会话或存储调用驱动，以及业务查询单独调用 block_on。它不能代替编译和代码审查。
- `--focused` 只缩小 Android 测试范围。它从 scripts/lib/android-focused.txt 逐个读取仓库内测试，在临时目录组装测试源集，运行 :app:testDebugUnitTest。该模式用于定向回归，不能报告成全量通过。定向列表包括 MessageWriterTest、RuntimeRequestsTest。Room 的 DatabaseTest 在 core/store 中，需运行默认的 Gradle test。两种模式都保留构建自带的 lint。
- `--offline` 使用 Gradle 本地缓存和 ~/.m2/repository 中的 Robolectric 依赖。需要预先准备依赖。它不限制 SSH 和 ADB，需要隔离时同时加 `--build-only`。
- `--skip-tests` 明确跳过 Rust 验证、Docker 测试和 Gradle 测试。保留协议检查、编译、签名与服务健康检查。不能与 `--focused` 共用。
- `--previous-apk` 仅用于 Android 签名构建，传入旧正式包以核对证书一致和 versionCode 严格递增。
- `bash tests/update.sh` 使用临时目录和模拟服务检查替换及回滚，无需真实设备或服务器。

## 服务部署

每次部署前取得相应目标的授权。下列命令会实际切换服务。默认 Relay 主机为 jdserver，可用 `--host` 指定 SSH 别名。

| 入口 | 行为 |
|---|---|
| `./scripts/update bridge` | 更新本机用户服务 oms-v3-bridge |
| `./scripts/update bridge --bridge-delay 90` | 校验完成后延迟 90 秒切换，便于先把结果返回手机 |
| `./scripts/update relay` | 更新远端系统服务 oms-v3-relay |
| `./scripts/update server` | 共用一轮 Rust 构建与验证，依次切换 Relay、Bridge |
| `./scripts/update android` | 构建 Debug 并尝试通过 ADB 安装 |
| `./scripts/update all --release` | 先完成双端构建与验证，再依次切换 Relay、安装 APK、切换 Bridge |

Rust 通过 app/server/Makefile 串行执行 make verify、make lab-build、make docker-test、make release-build 和 deploy/test-release.sh。按 [Rust 构建约束](../server/docs/build.md) 限制资源。入口默认使用本地镜像 oms-rust-tests:local，可用 OMS_TEST_IMAGE 覆盖。首次准备镜像可用 `docker build -f app/server/deploy/Dockerfile.tests -t oms-rust-tests:local app/server/deploy`。

- 已安装的 Bridge 在 ~/.local/lib/oms-v3，Relay 在 /usr/local/lib/oms-v3。该流程用于更新已健康运行的服务。首次安装需要单独配置。
- 切换前检查候选文件 SHA-256 和当前进程。每个服务在安装目录加锁、保留 .previous 硬链接、原子替换。切换后检查服务状态和主进程对应的可执行文件，Bridge 另查 $XDG_RUNTIME_DIR/oms-v3/bridge.sock 的 status。稳定三秒后再次检查。失败恢复原文件并重启。回滚成功仍以失败结束，回滚失败需人工处理。各服务独立回滚，跨主机没有事务保证。
- 本机 Bridge 切换由独立 systemd 用户单元执行，会断开其托管的会话。`--bridge-delay` 接受 1 至 3600 秒。定时成功只代表已安排。按输出的单元名运行 `journalctl --user -u <单元名>.service`，看到 switch OK 才能确认成功。期间若原文件已变更，会拒绝本次切换。

## Android 构建与安装

- scripts/lib/android-build 使用 Linux、systemd 用户管理器和 cgroup v2。可用内存至少 3 GiB。单 worker，Kotlin 在 Gradle 进程内编译，全量测试先单独编译 App 单测，退出编译进程后再运行 Gradle test，正式包依次独立运行 Kotlin 编译、发布 lint 分析、R8 压缩及最终组装。R8 阶段 JVM 仅使用一个逻辑处理器。各阶段失败即停止，避免多个阶段的 JVM 内存同时驻留。每阶段 MemoryHigh 2850M、MemoryMax 3000M、MemorySwapMax 0、CPUQuota 150%。优先使用 JAVA_HOME 或 Android Studio JBR。可选 UI 静态检查仅提供建议。
- 默认输出 app/android/app/build/outputs/apk/debug/app-debug.apk。加 `--release` 生成 release/app-release.apk，检查正式包名、arm64-v8a、非调试、v2/v3 签名和 zipalign，输出 SHA-256。架构及包名由 Gradle 控制。
- `--no-install` 只跳过 ADB，不能阻止服务器更新。默认选择首个在线设备，`--device` 可按机型或序列号筛选。ADB 安装失败时尝试把 APK 放到手机 Download 目录，不代表安装成功。Debug 包名带 .debug，正式包名为 dev.ddgrcf.sidekick。签名不一致时先核对来源，保留原应用数据。

### 正式签名与体积

- **签名配置读取顺序**（由 Gradle 解析，严禁提交凭据。只取一个来源，环境变量不完整时拒绝混用。相对路径以 app/android 为基准）：
  1. 环境变量：`SIDEKICK_KEYSTORE_PATH`、`SIDEKICK_KEYSTORE_PASSWORD`、`SIDEKICK_KEY_ALIAS`、`SIDEKICK_KEY_PASSWORD`（CI 推荐）
  2. 环境变量 `SIDEKICK_SIGNING_PROPS` 指定的 properties 文件
  3. 工程内被 `.gitignore` 忽略的 `app/android/keystore.properties`
  4. 本机持久化签名文件：`~/.config/sidekick-android/signing.properties` 与 `~/.config/sidekick-android/release.jks`（权限 `0600`）
- **首次初始化新签名库（若本机尚未创建）**：
  ```bash
  mkdir -p ~/.config/sidekick-android && chmod 700 ~/.config/sidekick-android
  keytool -genkeypair -keystore ~/.config/sidekick-android/release.jks -storetype PKCS12 \
    -keyalg RSA -keysize 2048 -validity 10000 -alias sidekick-release \
    -dname "CN=DDGRCF, OU=Sidekick, O=Sidekick, L=Local, ST=Local, C=CN"
  ```
  同时创建 `~/.config/sidekick-android/signing.properties`（`chmod 600`），写入 `storeFile`、`storePassword`、`keyAlias=sidekick-release`、`keyPassword`。**请妥善备份 `~/.config/sidekick-android/`**：一旦丢失签名证书，后续所有 Release 包都无法在同一包名下覆盖升级安装。
- **Release 体积裁剪与图标**：
  - Release 构建默认开启 **R8 代码裁剪（`isMinifyEnabled = true`）+ 资源压缩（`isShrinkResources = true`）**，规则维护在 `app/android/app/proguard-rules.pro`（保留 `kotlinx.serialization`、Wire Proto、Room 3、WorkManager）。
  - 仅打包真机 `arm64-v8a` ABI 与 `zh`/`en` 语言资源，并排除 `DebugProbesKt.bin`、多余证书与 BouncyCastle PQC 静态资源。
  - 项目标志源文件为 [assets/oms.svg](../../assets/oms.svg)。修改后在主仓库执行 `./scripts/icons` 生成 Android 背景、前景、单色主题图标和通知图标，执行 `./scripts/icons --check` 核对。启动和登录页复用自适应图标图层，终端入口使用 OmsMark.kt 内的小尺寸单色字形。
- **Debug 与 Release 行为差异**：
  - Release 构建 `BuildConfig.DEBUG = false`，会自动隐藏 Dev Login / Demo Preview 调试入口并禁用明文 HTTP（仅走 HTTPS `jdserver`）。
  - 若需临时指定版本号，可在 `app/android` 下配合 `-PversionCode=<int> -PversionName=<str>` 或修改 `app/android/app/build.gradle.kts` 中的默认版本。

---

## Git 提交与推送顺序

由于 `app/server` 和 `app/android` 是独立 Git 子模块，提交时先子模块、后主仓库。仅在明确授权推送时执行下列 push。

1. **有改动的子模块先提交推送**：
   - `git -C app/server add ... && git -C app/server commit -m "..." && git -C app/server push origin rust`
   - `git -C app/android add ... && git -C app/android commit -m "..." && git -C app/android push origin rust`
2. **主仓库更新记录、CHANGELOG 与子模块指针**：
   - 在根目录 `CHANGELOG.md` 的 `## [Unreleased]` 补充一条对应 `### Features` / `### Bug Fixes` / `### Docs` 记录。
   - `git add CHANGELOG.md app/server app/android ... && git commit -m "..." && git push origin rust`
3. **Android Release 发布到 GitHub Releases（如发版）**：统一用 `./scripts/release`，不要手工打 tag——手工 tag 跳过 bump 后，`adb install -r` 会因 versionCode 非递增拒绝覆盖升级。
   - 前置：先在主仓 `CHANGELOG.md` 的 `[Unreleased]` 写好本版条目（脚本只提醒、不会代写）；确认 `app/android` 工作区干净且目标版本 tag 不存在（脚本会硬性检查）。
   - 预览发布计划（默认 dry run，不写任何文件、不推送）：`./scripts/release`（versionName 自动 patch+1）；指定版本用 `./scripts/release android <X.Y.Z>`。
   - 正式发布：`./scripts/release --publish`（加 `--yes` 跳过确认）。脚本依次执行：`versionCode`+1 与 `versionName` bump → `./scripts/update android --release --no-install` 构建并验签 → 产物暂存为 `/tmp/sidekick-deploy/sidekick-v<ver>-arm64-v8a-release.apk`（含 `.sha256`）→ 在 `app/android` 提交 bump 并打 tag `v<ver>` → 用 `gh release create` 发布到 `DDGRCF/sidekick.android`。本机无 `gh` 时脚本只保留本地 tag，并提示手动推送 `rust` 与 tag。
