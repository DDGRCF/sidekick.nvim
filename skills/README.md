# sidekick bridge skills

让 AI agent 知道 sidekick bridge 的媒体通道：**在回复里写出文件路径，图片 / 视频 / 音频 / APK 就会作为附件发到用户的手机**；反过来，手机上传的附件落在会话工作区的 `.sidekick/attachments/`。

只写文档，不含可执行代码。行为以 `app/server/internal/bridge/media.go`、`media_upload.go` 为准。

## 安装（一条命令）

```bash
npx skills add DDGRCF/sidekick.nvim -g -y \
  --skill sidekick-bridge --skill sidekick-bridge-media \
  --skill sidekick-bridge-attachments --skill sidekick-bridge-doctor \
  -a pi -a codex -a claude-code -a antigravity -a devin -a opencode
```

- `-g` 装到全局（去掉则只装到当前项目）。
- `-y` 非交互；`-a` 指定 agent，可重复。
- `--skill` 必须写：本仓 `.agents/skills/` 里还有别的 skill，不加会把它们一起装上。
- 去掉 `-a` 时，`npx skills` 会自动探测本机已装的 agent 并让你勾选。
- 依赖 [vercel-labs/skills](https://github.com/vercel-labs/skills)（Node.js ≥ 22.20）。

各 agent 的落盘位置：

| Agent | `--agent` | 全局路径 |
| --- | --- | --- |
| pi | `pi` | `~/.agents/skills/` |
| Codex | `codex` | `~/.agents/skills/` |
| Claude Code | `claude-code` | `~/.claude/skills/` |
| Antigravity / agy | `antigravity` | `~/.gemini/config/skills/` |
| Devin for Terminal | `devin` | `~/.config/devin/skills/` |
| OpenCode | `opencode` | `~/.config/opencode/skills/` |

验证装上了：`npx skills list`。仓库是公开的，`npx skills` 走 https 克隆；离线或 fork 时把源换成本地路径（`npx skills add /path/to/sidekick.nvim …`）。

更新 / 查看 / 卸载：

```bash
npx skills check && npx skills update
npx skills list
npx skills remove sidekick-bridge sidekick-bridge-media sidekick-bridge-attachments sidekick-bridge-doctor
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
