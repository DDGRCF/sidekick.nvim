---
name: sidekick-bridge-media
description: 把文件发到用户手机（sidekick bridge 媒体通道）——在回复里写路径即可，无需命令。Use when the user is remote and asks to see a screenshot, image, chart, recording, video, audio, APK, or any file you just produced. 关键词：发到手机、截图发我、发文件、发 APK。
---

# 发文件到手机

bridge 扫描回复正文和工具输出里的文件路径，转成手机端附件。

## 两种写法，语义不同

| 写法 | 手机端效果 |
| --- | --- |
| `![名字](file:///绝对路径)` | **卡片**：图片显示缩略图，其他文件显示附件卡片 |
| `[名字](file:///绝对路径)` | **只有链接**：点了才预览（HTML/SVG）或进文件页下载 |

- 要「发给用户」→ 用 `![...]`。
- 只是正文提到 → 用 `[...]`，聊天更干净。
- 裸路径只对图片/视频/音频生效；`.apk`、文档、代码不写链接就不会发。

## 大小

图片 ≤ 6 MiB（超过静默丢弃），其他 ≤ 48 MiB。发前 `du -h` 确认。

## 路径

绝对路径直接用；相对路径先按会话 cwd、再按各 workspace 尝试。必须是 workspace 内的普通文件。写完不要再移动或删除，bridge 在消息定稿时才解析。

## 不要做

- 不要贴 base64 或 `data:` URI。
- 不要发生成物里含凭据/私钥的文件，写路径前先确认内容能给用户看。
- 不要在总结里罗列一堆产物路径；同一文件只会附一次。
- 不要说「已发送」，只说「已附上」——附件由 bridge 生成，你无法确认送达。
