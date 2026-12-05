---
name: sidekick-bridge-media
description: 把图片、视频、音频、APK 发送到用户手机（sidekick bridge 媒体通道）——在回复里写出文件路径即可，无需任何命令。Use when the user is on their phone via sidekick remote sync and asks to see a screenshot, image, chart, screen recording, video, audio clip or APK, or when you just produced one of those files and the user is remote. 关键词：发到手机、截图发我、发图片、发视频、发音频、发 APK。
---

# 发送媒体到手机（分）

bridge 会扫描**你的回复正文**和**工具输出**，把里面的媒体路径转成手机端附件。

## 怎么写

三种写法都会被识别，任选其一：

```markdown
![构建截图](/home/me/proj/out/shot.png)
[录屏](file:///home/me/proj/out/demo.mp4)
生成的图在 /home/me/proj/out/chart.webp ，可以点开看。
```

1. Markdown 图片：`![说明](路径)`
2. Markdown 文件链接：`[名字](file:///绝对路径)`（**路径含空格时必须用这种**）
3. 裸路径：单独一个以媒体扩展名结尾的路径 token（不能含空格）

## 支持的扩展名

| 类型 | 扩展名 | 大小上限 | 手机端 |
| --- | --- | --- | --- |
| 图片 | `.png` `.jpg` `.jpeg` `.webp` `.gif` | **6 MiB** | 内联缩略图（≤320px / 24 KiB），点开看原图 |
| 视频 | `.mp4` `.mov` `.webm` `.mkv` | 48 MiB | 分块流式播放 |
| 音频 | `.mp3` `.m4a` `.wav` `.ogg` `.opus` `.aac` `.flac` | 48 MiB | 分块流式播放 |
| 安装包 | `.apk` | 48 MiB | 安装卡片，**只有显式链接才会发** |

超过上限的图片会被**静默丢弃**（手机上什么都没有）。发送前先确认大小：`du -h <文件>`。

## 路径解析规则

1. 绝对路径直接用；相对路径先按会话 cwd，再按每个 bridge workspace 逐个尝试。
2. `~` 会展开；`file://` 前缀会被剥掉；其他 `scheme://` 一律忽略。
3. 文件必须是普通文件、非空、≤ 48 MiB。
4. 符号链接会先解析，解析后的真实路径必须仍在某个 workspace 内。

## 不要做的事

- 不要贴 base64 或 `data:` URI。
- 不要发送含凭据、令牌、私钥的截图或文件。附件会留在用户手机聊天记录里，写路径前先确认内容可以给用户看。
- 不要把媒体路径写进代码块或日志转储里当示例——那也会变成附件。你 `cat` / `grep` / `ls` 出来的内容里有媒体路径时同样会被附上，读日志和列目录时留意。
- 写完路径后不要再移动、改名或删除该文件：bridge 在消息定稿时才解析路径。
- 不要为了「顺手」在总结里罗列一堆产物路径；一条消息里相同内容（sha256 相同）只会附一次。
- 不要声称已发送：附件由 bridge 生成，你无法确认手机是否收到。写完路径就说「已附上」，不要保证送达。

## 自检

发之前跑一次 `sidekick-bridge-doctor` 里的检查顺序，尤其是图片 > 6 MiB、路径含空格、路径在 workspace 之外这三种。
