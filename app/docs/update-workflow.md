# App & Server 更新与发布流程

本流程统一规范 **Android 客户端**、**本机 `sidekick-bridge`** 与 **`jdserver` 生产环境 `sidekick-relay`** 的构建、校验、部署与提交顺序。统一入口脚本为根目录下的 `./scripts/update`。

---

## 1. 一键更新命令总览

```bash
./scripts/update relay      # 更新 jdserver 生产环境 sidekick-relay
./scripts/update bridge     # 更新并重启本机 sidekick-bridge
./scripts/update server     # 同时更新 relay + bridge（Rust 验证只跑一次）
./scripts/update android    # 检查 proto/UI、跑单测并构建安装 app-debug.apk
./scripts/update android --release  # 检查 proto/UI、跑单测并构建已签名的 app-release.apk
./scripts/update all        # 全量更新（relay + bridge + android）
```

常用参数：
- `--release`：构建已签名的 Android Release APK（`assembleRelease`，并自动调用 `apksigner verify` 验签），默认打 `debug` 包
- `--skip-tests`：跳过 Rust 验证和 Gradle 单测（仍保留 proto 同步校验、构建与服务健康检查）
- `--no-install`：仅构建 Android APK，不执行 ADB 安装/推送
- `--host <ssh_host>`：指定 Relay 部署主机（默认 `jdserver`）
- `--device <pattern>`：按机型或序列号筛选 ADB 设备（如 `--device V2419A`）

> 也可以在 `app/server` 下单独执行 `make deploy-relay RELAY_HOST=jdserver` 进行纯 Relay 原子部署。

---

## 2. 各端更新细节与校验标准

### 2.1 Rust Relay 与 Bridge

主仓库及两个子模块使用本地 `rust` 分支。部署前单独取得授权，先核对目标主机、已有服务和回滚副本。切换本机 Bridge 会中断由它托管的当前对话。

运行 `make verify` 和 `make release-build`，两端共用一次受限构建。按 `app/server/docs/verification.md` 完成隔离容器验收。默认脚本在现有安装目录内暂存并原子替换，随后重启并检查对应服务。

- Relay 使用 jdserver 的 `/usr/local/lib/oms-v3/sidekick-relay` 和 `oms-v3-relay`。
- 本机使用 `~/.local/lib/oms-v3/sidekick-bridge` 和用户服务 `oms-v3-bridge`。默认控制入口为 `$XDG_RUNTIME_DIR/oms-v3/bridge.sock`。

### 2.3 Android 客户端（`./scripts/update android`）

1. 执行 `app/android/scripts/sync-proto.sh --check`。
2. 可选：`.agents/skills/unslop-anything/scripts/detect.js` 是**本地开发 skill**，被 `.gitignore` 排除，CI 里不会存在。仅当该文件在本机存在且有 `node` 时（可经 `npx skills add DDGRCF/sidekick.nvim --skill unslop-anything -g -y` 安装），`./scripts/update android` 会在 Gradle 构建前对 `app/android/app/src/main/kotlin/dev/ddgrcf/sidekick/ui/` 跑该静态扫描；结果仅供参考，**不作为门禁**，其非零退出码被脚本容忍、不会中断构建。
3. 使用 `JAVA_HOME=/opt/android-studio/jbr`（或当前 `JAVA_HOME`）执行 `./gradlew test assembleDebug --no-daemon`（加 `--release` 时改为 `assembleRelease`）。
4. `--release` 模式下会自动调用 Android SDK `apksigner verify --print-certs` 对 `app-release.apk` 验签。
5. 检测到在线 ADB 设备后，执行 `adb -t <tid> install -r`（Debug 为 `app-debug.apk`，Release 为 `app-release.apk`）。若设备安装权限弹窗未放行或发生签名冲突，自动回退 `adb push` 到 `/sdcard/Download/sidekick-debug.apk` 或 `/sdcard/Download/sidekick-release.apk`，并检查 `dumpsys package dev.ddgrcf.sidekick` 更新时间。

#### Release 签名包打包、图标与体积裁剪

- **签名配置读取顺序**（均在 Git 忽略范围外或 `.gitignore` 忽略，严禁提交到仓库）：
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
  - 桌面图标采用纯矢量 Adaptive Icon（`ic_launcher_background` / `ic_launcher_foreground` / `ic_launcher_monochrome`）。
- **Debug 与 Release 行为差异**：
  - Release 构建 `BuildConfig.DEBUG = false`，会自动隐藏 Dev Login / Demo Preview 调试入口并禁用明文 HTTP（仅走 HTTPS `jdserver`）。
  - 从旧的 Debug 包首次切换安装 Release 包时，Android 会因签名证书不同报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，需先卸载手机上的旧版包（`adb uninstall dev.ddgrcf.sidekick`）后再装 Release 包。
  - 若需临时指定版本号，可在 `app/android` 下配合 `-PversionCode=<int> -PversionName=<str>` 或修改 `app/android/app/build.gradle.kts` 中的默认版本。

---

## 3. Git 提交与推送顺序

由于 `app/server` 和 `app/android` 是独立 Git 子模块，更新代码后必须**先子模块、后主仓库**：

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
