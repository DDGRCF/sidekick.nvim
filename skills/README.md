# sidekick bridge skills

让 AI agent 知道 sidekick bridge 的媒体通道：**在回复里写出文件路径，支持的图片、HTML、SVG、Markdown 和音视频可以自动成卡。普通链接按需打开，APK 等任意普通文件可以显式投递**；反过来，手机上传的附件落在会话工作区的 `.sidekick/attachments/`。

只写文档，不含可执行代码。行为以 `app/server/src/bridge/media.rs`、`media/attachments.rs` 和 `media_upload.rs` 为准。

## 安装

依赖 [vercel-labs/skills](https://github.com/vercel-labs/skills)（Node.js ≥ 22.20）。仓库是公开的，`npx skills` 走 https 克隆；离线或 fork 时把源换成本地路径（`npx skills add /path/to/sidekick.nvim …`）。

### 1. 推荐：交互选择（先看清楚再装）

```bash
npx skills add DDGRCF/sidekick.nvim -g \
  --skill sidekick-bridge --skill sidekick-bridge-media \
  --skill sidekick-bridge-attachments --skill sidekick-bridge-doctor
```

不加 `-a` 也不加 `-y`，CLI 会：

1. 探测本机**已安装**的 agent（判据是目录是否存在，不看二进制和版本：`~/.pi/agent`、`~/.codex`、`~/.claude`、`~/.config/opencode`、`~/.gemini/config`、`~/.config/devin`），
2. 检测到多个 → 弹 `Which agents do you want to install to?` 多选框；检测到 0 个 → 才列出全部 agent 让你选。

多选框操作：输入即搜索 · `space` 勾选 · `ctrl+a` 全选当前过滤结果 · `Universal (.agents/skills)` 分组锁定（Pi / Codex / OpenCode 等共享这一份，不需要单独建目录）· 默认值取上次选择，首次是 `claude-code` / `opencode` / `codex` / `grok`。

一处值得知道的连带效应：只要选中了任意一个共享 `.agents/skills` 的 agent，`ensureUniversalAgents` 会把整个 universal 分组一并算进去（包括本机没装的），因为它们读的是同一份文件，不需要额外动作。

### 2. 固定目标 agent

```bash
npx skills add DDGRCF/sidekick.nvim -g \
  --skill sidekick-bridge --skill sidekick-bridge-media \
  --skill sidekick-bridge-attachments --skill sidekick-bridge-doctor \
  -a pi -a codex -a claude-code -a antigravity -a devin -a opencode
```

`-a` 会**跳过本机探测**：列表里没装的 agent 也会建目录并装进去。只有在你确定这些 agent 都要用时才这样写。

### 3. 无人值守（CI 或脚本）

```bash
npx skills add DDGRCF/sidekick.nvim -g -y -a '*' \
  --skill sidekick-bridge --skill sidekick-bridge-media \
  --skill sidekick-bridge-attachments --skill sidekick-bridge-doctor
```

`-y` 会同时跳过 agent 多选和 skill 多选：**不写 `--skill` 就会把整个仓库里所有 skill 一起装上**（本仓 `.agents/skills/` 被 gitignore，但作者本地克隆里可能还在）。想全装就写 `-a '*'` 或 `--all`，别用 `-y` 当“只是跳过确认”用。

### 落盘位置

| Agent | `--agent` | 全局路径 | 由谁写 |
| --- | --- | --- | --- |
| pi | `pi` | `~/.agents/skills/` | 直接写（universal） |
| Codex | `codex` | `~/.agents/skills/` | 直接写（universal） |
| OpenCode | `opencode` | `~/.agents/skills/` | 直接写（universal，**不建** `~/.config/opencode/skills`） |
| Claude Code | `claude-code` | `~/.claude/skills/` | 软链 → `~/.agents/skills/` |
| Antigravity / agy | `antigravity` | `~/.gemini/config/skills/` | 软链 → `~/.agents/skills/` |
| Devin for Terminal | `devin` | `~/.config/devin/skills/` | 软链 → `~/.agents/skills/` |

`-g` 装到全局（去掉则只装到当前项目的 `.agents/skills/`）。验证装上了：`npx skills list -g`。

更新 / 查看 / 卸载：

```bash
npx skills check && npx skills update
npx skills list -g
npx skills remove -g sidekick-bridge sidekick-bridge-media sidekick-bridge-attachments sidekick-bridge-doctor
```

## 结构（总分）

| Skill | 角色 | 内容 |
| --- | --- | --- |
| `sidekick-bridge` | 总 | 能力总览、何时用、三条硬规则、bridge 托管前提、子 skill 路由 |
| `sidekick-bridge-media` | 分 | agent → 手机：三种写法、扩展名、大小上限、路径解析、禁忌 |
| `sidekick-bridge-attachments` | 分 | 手机 → agent：`@.sidekick/attachments/...` 怎么读 |
| `sidekick-bridge-doctor` | 分 | 传输失败时的固定排查顺序 |

## 维护

改动 bridge 媒体行为（扩展名、大小上限、路径解析、上传落盘目录）时，同步改这里的数字，并更新 `CHANGELOG.md`。
