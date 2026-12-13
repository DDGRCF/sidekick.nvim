---
name: sidekick-bridge-doctor
description: 排查「文件没有出现在用户手机上」或「手机上传的附件读不到」——按固定顺序检查会话托管、路径、白名单、大小、扩展名。Use when a media file you referenced in a reply did not show up on the user's phone in a sidekick remote session, or when an `@.sidekick/attachments/...` path cannot be read. 关键词：没收到、没发过去、手机上看不到、附件丢了、发不出去。
---

# 排查媒体传输（分）

按顺序查，命中哪一条就修哪一条，不要跳着猜。

## A. agent → 手机：文件没到手机

1. **会话是不是 bridge 托管的？**
   手机上根本看不到这个会话 → 写多少路径都没用。问用户「手机上能看到这个会话吗」。
2. **文件存在吗？** `ls -l <路径>` —— 必须存在、是普通文件、非 0 字节。
3. **扩展名在白名单里吗？**
   图片 `.png .jpg .jpeg .webp .gif`；视频 `.mp4 .mov .webm .mkv`；音频 `.mp3 .m4a .wav .ogg .opus .aac .flac`。
   白名单只管裸路径和普通链接：`.apk` `.svg` `.pdf` `.heic` `.avi` `.m4v` 等写裸路径或 `[名字](file:///...)` 不会变成附件。但写 `![名字](file:///绝对路径)` 是显式交付，会绕过扩展名白名单——任意普通文件（仍受大小与 workspace 限制）都能成卡片。
4. **大小超了吗？** `du -h <路径>`
   - 图片 > 6 MiB → 静默丢弃。压一下再发：`ffmpeg -i in.png -vf scale=1600:-1 out.jpg`（或用你环境里现成的工具）。
   - 任何文件 > 48 MiB → 不发。裁剪或转码。
5. **路径在 workspace 白名单内吗？**
   `readlink -f <路径>`，再和 `~/.config/sidekick-bridge/config.toml` 里 `workspaces` 的每一项比对。真实路径必须落在其中一项之内（`..` 越界、软链到外部都算越界）。
6. **路径写法对吗？**
   - 含空格 → 两种链接写法的目标都匹配不了带空格的路径（bridge 正则到空格即截断）；把文件复制/改名成无空格路径（仍落在 workspace 内）再引用。
   - 写成了 http(s) 链接或 `data:` → 不会发，改成本地路径。
   - `.apk` 只写了裸路径或普通 `[app.apk](file:///绝对路径)` 链接 → 前者不在白名单、后者只是可点击链接，都不会成卡片；改成显式 `![app.apk](file:///绝对路径)`。
7. **路径出现在哪？** 只有你的**回复正文**和**工具输出**会被扫描；写在内部思考里不算。

## B. 手机 → agent：附件读不到

1. `ls -l <cwd>/.sidekick/attachments/`
2. `pwd` 确认 cwd 与用户会话一致。
3. 0 字节 → 上传中断，让用户重发。
4. > 16 MiB 的附件手机端上传会失败，让用户压缩或改用别的通道。

## 仍然不通时

把下面三项给用户，让用户去查 bridge：会话 sid、文件真实路径（`readlink -f`）、`du -h` 的大小。不要自己改 bridge 配置，也不要猜「可能是网络问题」。
