---
name: sidekick-bridge
description: sidekick Bridge 能力总览——当会话跑在 sidekick bridge（手机远程同步）下时，把图片、视频、音频、APK 发到用户手机，或读取用户从手机上传的附件。Use when the session may be remote-controlled from the user's phone (sidekick remote sync), when the user asks to send/show a screenshot, image, video, audio or APK to their phone, or when a user message references `@.sidekick/attachments/...`. 关键词：发到手机、发给手机、截图发我、远程会话、bridge、手机附件。
---

# sidekick Bridge（总）

sidekick bridge 是跑在用户电脑上的守护进程，把当前 agent 会话同步到用户的 Android 手机。
它已经内置媒体通道：**你不需要调用任何命令，只要在回复里写出文件路径，bridge 就会把文件作为附件发到手机。**

## 能力

| 方向 | 能力 | 详见 |
| --- | --- | --- |
| agent → 手机 | 发送图片 / 视频 / 音频 / APK | `sidekick-bridge-media` |
| 手机 → agent | 读取用户从手机上传的附件 | `sidekick-bridge-attachments` |
| 排查 | 附件没出现在手机上时怎么查 | `sidekick-bridge-doctor` |

## 何时用

- 用户说「发到手机」「截图发我」「把录屏给我看」，或你刚生成了一张图 / 一段视频 / 一个安装包且用户在手机上。
- 用户消息里出现 `@.sidekick/attachments/...` 行。

## 三条硬规则

1. **写路径，不写数据。** 只写文件路径。base64、`data:` URI、http(s) 链接都不会变成附件。
2. **路径必须落在 bridge 的 workspace 白名单内**（`~/.config/sidekick-bridge/config.toml` 的 `workspaces`），符号链接解析后也不能越界。
3. **不要乱写路径。** 你写的每个媒体路径都会变成手机上的一个附件；只在你确实想让用户看到时写。

## 适用范围

需要由 Bridge 托管的会话。当前版本的使用条件、文件限制和安装方式见 [Docklet Bridge Skills](https://github.com/DDGRCF/docklet/tree/main/skills)。
