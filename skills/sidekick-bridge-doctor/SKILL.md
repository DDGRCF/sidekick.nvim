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
3. 确认文件由 Bridge 运行账号可读。绝对路径可在工作区外，软链接解析后的目标必须是普通文件。目录、设备、管道及 /proc、/dev、/sys 下的文件不可用。
4. 图片卡片上限 6 MiB，其他卡片上限 48 MiB，超过时使用普通下载链接，最大 512 MiB。
5. 使用 `![名字](file:///绝对路径)` 明确发卡片，空格写成 %20。普通链接只在用户点击后打开。助手正文中的本地图片、HTML、SVG、Markdown 和音视频路径可自动成卡，工具日志、代码示例、远程网址不自动投递。
6. 同一消息最多 6 张新卡。文件发生改动后需重新获取消息，避免把不同版本的分块混合。

## B. 手机 → agent：附件读不到

1. `ls -l <cwd>/.sidekick/attachments/`
2. `pwd` 确认 cwd 与用户会话一致。
3. 0 字节 → 上传中断，让用户重发。
4. > 16 MiB 的附件手机端上传会失败，让用户压缩或改用别的通道。

## 仍然不通时

把下面三项给用户，让用户去查 bridge：会话 sid、文件真实路径（`readlink -f`）、`du -h` 的大小。不要自己改 bridge 配置，也不要猜「可能是网络问题」。
