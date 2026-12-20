# ⚡ Oh My Sidekick

**A multi-agent workspace for Neovim and Android.** Start a task on your phone, switch between Pi and Codex in Neovim, then return to your phone to approve a command or read the test report.

[![Sidekick demo showing Android and Neovim sharing a task, switching agent tabs and handing work from Pi to Codex](assets/sidekick-demo.webp)](https://raw.githubusercontent.com/DDGRCF/sidekick.nvim/b6fd74fa348b900d179ccae4d1a0b8da84fcf365/sidekick-collab.mp4)

**[Download the full demo](https://raw.githubusercontent.com/DDGRCF/sidekick.nvim/b6fd74fa348b900d179ccae4d1a0b8da84fcf365/sidekick-collab.mp4)** · 75 seconds · 1080p MP4 · 26.5 MiB · Chinese captions

The demo uses sample replies and illustrates device handoff. The Neovim recording shows agent tabs, a handover with recent output, and workspace restore with tmux.

[![Neovim 0.11+](https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)
[![Copilot NES](https://img.shields.io/badge/Copilot-NES%20LSP-blue?logo=github&logoColor=white)](https://github.com/github/copilot-language-server-release)
[![Multiplexers](https://img.shields.io/badge/Mux-tmux%20%7C%20zellij-orange)](https://github.com/tmux/tmux)
![Tests](https://img.shields.io/badge/Tests-100%25%20Passing-brightgreen)

---

## 🚀 Why Oh My Sidekick?

AI coding is no longer one assistant at a time — you supervise a fleet of agents, hand work between models, and expect them to keep running when you walk away. Oh My Sidekick is built around that workflow:

1. **Multi-Agent Command Center**: Run **Claude Code, OpenAI Codex, Antigravity, Pi, Grok, Copilot CLI, OpenCode, Cursor, Crush, Devin, and omp** simultaneously in tabbed Neovim terminal panes with mouse support, a unified agent picker, zoom toggle (`<a-z>`), unread badges, and auto file reloading. Fork a running conversation to another model (`<A-f>`) or reference one agent's output into another (`<A-a>`) without copying transcripts.
2. **Your Agents, On Your Phone**: The **Android app** mirrors the same live sessions through the bridge (Noise E2E encryption — the relay only forwards ciphertext): continue a turn, approve a waiting agent, ask a `/btw` side question, compact the session, or switch to a native terminal view, with completion/approval/error notifications even when the app is in the background.
3. **Sessions That Outlive the Editor**: Agents persist in `tmux`/`zellij` multiplexers or the native RPC runtime, background edits reload your buffers, and workspace restore brings your agent tabs back. One picker switches local, background, and App sessions.
4. **NES at the Keyboard**: When you're back editing, Copilot **Next Edit Suggestions** suggest multi-line edits with word- & char-level diffs and per-hunk interactive review.

> Oh My Sidekick is a fork of [folke/sidekick.nvim](https://github.com/folke/sidekick.nvim), which built the Copilot NES engine and the multi-agent CLI harness this project stands on. The fork adds the Android app link (bridge + relay + native RPC sessions), the unified session picker across local/background/App/history sessions, and workspace persistence & restore.

---

## 🎬 Visual Tour & Architecture

### 1. Multi-Agent CLI Workbench (Tabbed Container & Context Injection)
Full-featured terminal harness running your favorite agent CLIs side-by-side with your buffer, featuring one-key context capture (`{selection}`, `{diagnostics}`, `{treesitter_scope}`).

Key points:

- `<a-s>` / `<c-g>` opens the agent picker, which switches local, background (mux), and App (bridge) sessions in one list with All / Open / Working / Done / Errors / Pinned filters and unread markers; detached agents are marked `⏸`.
- `<A-f>` forks a conversation to another tool and `<A-a>` references a running agent's latest output — no transcript copying; `<a-z>` zooms the panel.
- Sessions survive Neovim exits (tmux/zellij multiplexers or the native RPC runtime), background edits reload your buffers automatically, and workspace restore brings your agent tabs back.

### 2. Same Sessions, On Your Phone (Android App Link)
The same conversation is mirrored to the Android app through the bridge (Noise E2E encrypted; the relay only forwards ciphertext), so an agent keeps working on this machine while you supervise it from anywhere:

- Continue turns, approve waiting requests, ask a `/btw` side question (answered without polluting the main thread), or `/compact` the session — from the phone.
- Completion, approval, and error notifications reach you even when the app is backgrounded, including offline push.
- Media flows both ways: screenshots, recordings, and APKs the agent produces arrive as attachments, and files you send from the phone land in the session workspace.

### 3. Copilot NES at the Keyboard (from upstream)
Automatic multi-line diff suggestions triggered as you type — inherited from upstream folke/sidekick.nvim. Accept line-by-line, hunk-by-hunk, or review in a floating side-by-side split.

Key points:

- Suggestions arrive automatically after a short pause in insert mode (debounced, 300ms by default), with word- and character-level inline highlights.
- Review is per hunk: `a` accepts the hunk under the cursor, `r` rejects it, `A` accepts all, and `]c` / `[c` jump between hunks; `<Tab>` jumps to the next suggestion or applies it. Use `:Sidekick nes review` for a floating side-by-side review.

A suggestion shown inline, in place — the active hunk is highlighted in your buffer with word-level diffs underlined, so you can accept or reject without leaving the editor:

![NES review in a real Neovim session](assets/real-nes-preview.svg)

---

## ✨ Features

- **🤖 Multi-Agent CLI Command Center**
  - 🗂️ **Tabbed Agent Workspace**: Multi-tab terminal container with custom winbar icons, status indicators (`idle ○`, `working ●`, `waiting ◐`, `done ✓`, `error !`), and unread markers.
  - 🔍 **Rich Agent Picker**: Fast fuzzy picker (`<a-s>` / `<c-g>` in terminal mode) switching local, background, detached, App, and history sessions, with filter tabs (`All`, `Open`, `Working`, `Done`, `Errors`, `Pinned`) and terminal preview tails.
  - 🔀 **Cross-Agent Fork & Reference**: Fork conversations between different AI tools (`<A-f>`) or reference another agent's session output (`<A-a>`).
  - ⤢ **Terminal Zoom & Resize**: One-key full-height zoom toggle (`<a-z>`) and interactive size adjustment.
  - 🧠 **Context-Aware Prompt Injection**: Pass `{selection}`, `{file}`, `{diagnostics}`, `{treesitter_scope}`, and git diffs with `<C-p>`.
  - 🔄 **Live Buffer Auto-Reloading**: Automatically detects when background AI tools modify your files and refreshes the buffers safely.
  - 💾 **Workspace State Persistence**: Remembers active agent tabs and restores sessions automatically or on-demand, batched by directory or project.
  - 🔌 **Tmux, Zellij & Native RPC Sessions**: Keeps background tasks executing even across editor restarts, via multiplexers or the native RPC runtime.

- **📱 Android App Link**
  - 🔐 **E2E-Encrypted Bridge**: Noise pairing between phone and this machine; the relay only forwards ciphertext and cannot read your conversations.
  - 💬 **Same Sessions, Anywhere**: Live sessions in a unified chat view (or a native VT100 terminal) — continue turns, approve waiting requests, ask `/btw` side questions, and `/compact` the session from your phone.
  - 🔔 **Attention Notifications**: Completion, approval, and error alerts, with offline push when the app is backgrounded or killed.
  - 📎 **Media Both Ways**: Screenshots, recordings, and APKs the agent produces arrive as attachment cards; files you send from the phone land in the session workspace (`.sidekick/attachments/`).

- **⚡ Copilot Next Edit Suggestions (NES)** _(from upstream)_
  - 🔍 **Real-Time Diff Suggestions**: Fetches suggestions automatically when you pause typing (debounced).
  - 🎨 **Granular Syntax Diffs**: Treesitter-based diffing down to the character and word level.
  - 🔀 **Interactive Side-by-Side Review**: Floating dual-pane review window (`:Sidekick nes review`) with hunk jumping (`]c`/`[c`), accept hunk (`a`), reject hunk (`r`), and accept all (`A`).
  - 📍 **Statusline & Extmark Integration**: Native statusline component and inline virtual text indicators.

---

## 📦 Requirements

- **Neovim** `>= 0.11.2`
- For NES only: the official [copilot-language-server](https://github.com/github/copilot-language-server-release) enabled with `vim.lsp.enable` — the multi-agent CLI workbench and Android app link work without it (disable NES with `nes.enabled = false`).
  - Bundled by [copilot.lua](https://github.com/zbirenbaum/copilot.lua), [copilot.vim](https://github.com/github/copilot.vim), or standalone via `npm` / `mason.nvim`.
- **Optional Enhancements**:
  - [snacks.nvim](https://github.com/folke/snacks.nvim) (Recommended for agent picker and prompt search)
  - [nvim-treesitter-textobjects](https://github.com/nvim-treesitter/nvim-treesitter-textobjects) (for `{function}` and `{class}` context capture)
  - Any supported AI CLI tools: `claude`, `codex`, `antigravity`, `pi`, `copilot`, `grok`, etc.
    see the [🤖 AI CLI Integration](#-ai-cli-integration) section for details.
  - `tmux` or `zellij` for persistent session management

---

## ⚡ Quick Start

1. Install via your package manager.
2. Enable Copilot LSP (`vim.lsp.enable("copilot")`).
3. Run `:checkhealth sidekick` to verify dependencies.
4. Press `<leader>aa` to open your agent workbench, or type code and press `<Tab>` to apply Copilot edit suggestions.

## 📥 Installation

Install with your favorite package manager. With [lazy.nvim](https://github.com/folke/lazy.nvim):

<!-- setup_base:start -->

```lua
{
  "DDGRCF/sidekick.nvim",
  opts = {
    -- add any options here
    cli = {
      mux = {
        backend = "zellij",
        enabled = true,
      },
    },
  },
  keys = {
    {
      "<tab>",
      function()
        -- if there is a next edit, jump to it, otherwise apply it if any
        if not require("sidekick").nes_jump_or_apply() then
          return "<Tab>" -- fallback to normal tab
        end
      end,
      expr = true,
      desc = "Goto/Apply Next Edit Suggestion",
    },
    {
      "<c-.>",
      function() require("sidekick.cli").focus() end,
      desc = "Sidekick Focus",
      mode = { "n", "t", "i", "x" },
    },
    {
      "<leader>aa",
      function() require("sidekick.cli").toggle() end,
      desc = "Sidekick Toggle CLI",
    },
    {
      "<leader>as",
      function() require("sidekick.cli").select() end,
      -- Or to select only installed tools:
      -- require("sidekick.cli").select({ filter = { installed = true } })
      desc = "Select CLI",
    },
    {
      "<leader>ad",
      function() require("sidekick.cli").close() end,
      desc = "Detach a CLI Session",
    },
    {
      "<leader>at",
      function() require("sidekick.cli").send({ msg = "{this}" }) end,
      mode = { "x", "n" },
      desc = "Send This",
    },
    {
      "<leader>af",
      function() require("sidekick.cli").send({ msg = "{file}" }) end,
      desc = "Send File",
    },
    {
      "<leader>av",
      function() require("sidekick.cli").send({ msg = "{selection}" }) end,
      mode = { "x" },
      desc = "Send Visual Selection",
    },
    {
      "<leader>ap",
      function() require("sidekick.cli").prompt() end,
      mode = { "n", "x" },
      desc = "Sidekick Select Prompt",
    },
    -- Example of a keybinding to open Claude directly
    {
      "<leader>ac",
      function() require("sidekick.cli").toggle({ name = "claude", focus = true }) end,
      desc = "Sidekick Toggle Claude",
    },
  },
}
```

<!-- setup_base:end -->

> [!TIP]
> It's a good idea to run `:checkhealth sidekick` after install.

<details>
  <summary>Integrate <code>&lt;Tab&gt;</code> in insert mode with <a href="https://github.com/saghen/blink.cmp">blink.cmp</a></summary>

<!-- setup_blink:start -->

```lua
{
  "saghen/blink.cmp",
  ---@module 'blink.cmp'
  ---@type blink.cmp.Config
  opts = {

    keymap = {
      ["<Tab>"] = {
        "snippet_forward",
        function() -- sidekick next edit suggestion
          return require("sidekick").nes_jump_or_apply()
        end,
        function() -- if you are using Neovim's native inline completions
          return vim.lsp.inline_completion.get()
        end,
        "fallback",
      },
    },
  },
}
```

<!-- setup_blink:end -->

</details>

<details>
  <summary>Custom <code>&lt;Tab&gt;</code> integration for <b>insert mode</b></summary>

<!-- setup_custom:start -->

```lua
{
  "DDGRCF/sidekick.nvim",
  opts = {
    -- add any options here
  },
  keys = {
    {
      "<tab>",
      function()
        -- if there is a next edit, jump to it, otherwise apply it if any
        if require("sidekick").nes_jump_or_apply() then
          return -- jumped or applied
        end

        -- if you are using Neovim's native inline completions
        if vim.lsp.inline_completion.get() then
          return
        end

        -- any other things (like snippets) you want to do on <tab> go here.

        -- fall back to normal tab
        return "<tab>"
      end,
      mode = { "i", "n" },
      expr = true,
      desc = "Goto/Apply Next Edit Suggestion",
    },
  },
}
```

<!-- setup_custom:end -->

</details>

After installation sign in with `:LspCopilotSignIn` if prompted.

## ⚙️ Configuration

The module ships with safe defaults and exposes everything through
`require("sidekick").setup({ ... })`.

<details>
<summary>Default settings</summary>

<!-- config:start -->

```lua
---@class sidekick.Config
local defaults = {
  nes = {
    ---@type boolean|fun(buf:integer):boolean?
    enabled = function(buf)
      return vim.g.sidekick_nes ~= false and vim.b.sidekick_nes ~= false
    end,
    debounce = 300,
    trigger = {
      -- events that trigger sidekick next edit suggestions
      events = { "ModeChanged i:n", "TextChanged", "User SidekickNesDone" },
    },
    clear = {
      -- events that clear the current next edit suggestion
      events = { "TextChangedI", "InsertEnter" },
      esc = true, -- clear next edit suggestions when pressing <Esc>
    },
    ---@class sidekick.diff.Opts
    ---@field inline? "words"|"chars"|false Enable inline diffs
    ---@field show? "always"|"cursor" `cursor` will only show the diff when the cursor is at the edit position.
    diff = {
      inline = "words",
      show = "always",
    },
    review = {
      -- show a compact progress summary for active suggestions
      ---@type boolean|{icon?:boolean, current?:boolean, details?:boolean}
      summary = true,
      -- floating side-by-side preview used by `:Sidekick nes review`
      preview = {
        width = 0.9,
        height = 0.8,
        border = "rounded",
        winblend = 0,
      },
    },
    signs = true, -- show signs for next edit suggestions
    jumplist = true, -- add an entry to the jumplist
  },
  -- Work with AI cli tools directly from within Neovim
  cli = {
    watch = true, -- notify Neovim of file changes done by AI CLI tools
    status = {
      -- With no tool-specific status adapter, output becoming quiet after this
      -- delay marks a working agent as done.
      quiet_ms = 2000,
      -- Install Sidekick bridge hooks into supported agent CLI configuration files.
      -- Set to false to manage hooks manually.
      native_hooks = true,
      -- Notify when a background agent enters one of these states.
      -- Set to `false` to disable all agent status notifications.
      notify = {
        waiting = true,
        error = true,
        -- Generic adapters infer `done` from `quiet_ms`, so this stays quiet
        -- by default to avoid noisy or premature completion notifications.
        done = false,
      }, ---@type false|sidekick.cli.StatusNotify
    },
    workspace = {
      enabled = true,
      autosave = true,
      -- Reopen used conversations left in this directory at the last normal exit.
      autorestore = false,
      restore_tabpages = true,
      -- Limit concurrent native resume verification during startup and command restores.
      restore_concurrency = 2,
      resume_timeout_ms = 15000,
    },
    agent_picker = {
      -- `auto` uses Snacks when available and falls back to `vim.ui.select`.
      provider = "auto", ---@type "auto"|"snacks"|"native"
      -- Maximum terminal-output tail shown in the agent preview.
      preview_lines = 500,
      -- Maximum bytes retained by terminal and multiplexer previews.
      preview_bytes = 64 * 1024,
      -- Keep pinned agents when running the completed-agent cleanup action.
      preserve_pinned = true,
    },
    ---@class sidekick.win.Opts
    win = {
      --- This is run when a new terminal is created, before starting it.
      --- Here you can change window options `terminal.opts`.
      ---@param terminal sidekick.cli.Terminal
      config = function(terminal) end,
      wo = {}, ---@type vim.wo
      bo = {}, ---@type vim.bo
      layout = "right", ---@type "float"|"left"|"bottom"|"top"|"right"
      --- Options used when layout is "float"
      ---@type vim.api.keyset.win_config
      float = {
        width = 0.9,
        height = 0.9,
        border = "rounded",
      },
      -- Options used when layout is "left"|"bottom"|"top"|"right"
      ---@type vim.api.keyset.win_config
      split = {
        width = 80, -- set to 0 for default split width
        height = 20, -- set to 0 for default split height
      },
      --- Agent tabs shown in the shared Sidekick container. The renderer is
      --- standalone, but links to bufferline.nvim highlights when available.
      tabs = {
        enabled = true,
        max_name_length = 28,
        -- true shows a close button on every tab, false hides all close buttons.
        show_close = "active", ---@type boolean|"active"
        show_status = true, -- show the agent activity icon
        show_attention = true, -- show an unread output marker
        show_cwd = false, -- include the agent working directory in the title
        ---@type "space"|"thin"|"thick"|"slant"|"slope"|"padded_slant"|"padded_slope"|{left:string,right:string}
        separator_style = "space",
        --- Set per-tool brand icons here. They are used throughout the CLI UI.
        --- Unconfigured tools use their name in tabs and omit the icon in pickers.
        --- Do not include surrounding whitespace; renderers add their own spacing.
        icons = {
          antigravity = "󱚣",
          claude = "󰚩",
          codex = "󱠡",
          copilot = "",
          crush = "󰛡",
          cursor = "󰅴",
          devin = "◆",
          grok = "󱚥",
          omp = "󰠭",
          opencode = "󰄛",
          pi = "󰠭",
        }, ---@type table<string, string>
        status = { ---@type table<sidekick.cli.ActivityStatus, string>
          idle = "○",
          starting = "◌",
          -- Second frame of the `starting` blink. `◌` and `◍` are the same glyph
          -- at different fill levels, so the pair reads as work filling in.
          starting_dim = "◍",
          working = "●",
          waiting = "◐",
          done = "✓",
          error = "!",
          -- Live in the multiplexer but not attached to this editor; `<CR>`
          -- from the agent picker reattaches it.
          detached = "⏸",
        },
      },
      --- CLI Tool Keymaps (default mode is `t`)
      ---@type table<string, sidekick.cli.Keymap|false>
      keys = {
        buffers       = { "<c-b>", "buffers"   , mode = "t" , desc = "open buffer picker" },
        files         = { "<c-f>", "files"     , mode = "t" , desc = "open file picker" },
        hide_n        = { "q"    , "hide"      , mode = "n" , desc = "hide the agent container" },
        hide_ctrl_q   = { "<c-q>", "hide"      , mode = "n" , desc = "hide the agent container" },
        hide_ctrl_dot = { "<c-.>", "hide"      , mode = "nt", desc = "hide the agent container" },
        hide_ctrl_z   = { "<c-z>", "blur"      , mode = "nt", desc = "go back to the previous window without hiding the agent container" },
        prompt        = { "<c-p>", "prompt"    , mode = "t" , desc = "insert prompt or context" },
        agent_ref_t    = { "<a-a>", "reference" , mode = "t" , desc = "reference another running agent" },
        agent_fork_t  = { "<a-f>", "fork"       , mode = "t" , desc = "fork the current agent conversation" },
        stopinsert    = { "<c-q>", "stopinsert", mode = "t" , desc = "enter normal mode" },
        normal_cr     = { "<cr>" , "insert_cr" , mode = "n" , desc = "send <cr> to the terminal and enter terminal mode" },
        agent_prev    = { "<s-h>"       , "prev"            , mode = "n", desc = "previous agent" },
        agent_prev_b  = { "[b"          , "prev"            , mode = "n", desc = "previous agent" },
        agent_next    = { "<s-l>"       , "next"            , mode = "n", desc = "next agent" },
        agent_next_b  = { "]b"          , "next"            , mode = "n", desc = "next agent" },
        agent_move_l  = { "[B"          , "move_prev"       , mode = "n", desc = "move agent tab left" },
        agent_move_r  = { "]B"          , "move_next"       , mode = "n", desc = "move agent tab right" },
        agent_pick_t  = { "<a-s>"       , "pick"            , mode = "t", desc = "pick an agent" },
        agent_pick_c  = { "<c-g>"       , "pick"            , mode = "t", desc = "pick an agent" },
        agent_ref     = { "<leader>ba"  , "reference"       , mode = "n", desc = "reference another running agent" },
        agent_fork    = { "<leader>bf"  , "fork"            , mode = "n", desc = "fork the current agent conversation" },
        scroll_up     = { "<a-u>"       , "scroll_up"       , mode = "nt", desc = "scroll agent output up" },
        scroll_down   = { "<a-d>"       , "scroll_down"     , mode = "nt", desc = "scroll agent output down" },
        agent_back    = { "<leader>bb"  , "previous"        , mode = "n", desc = "previously active agent" },
        agent_back_bt = { "<leader>`"   , "previous"        , mode = "n", desc = "previously active agent" },
        agent_pin     = { "<leader>bp"  , "pin"             , mode = "n", desc = "pin agent" },
        agent_close   = { "<leader>bd"  , "close_current"   , mode = "n", desc = "close agent" },
        agent_others  = { "<leader>bo"  , "close_others"    , mode = "n", desc = "close other agents" },
        agent_left    = { "<leader>bl"  , "close_left"      , mode = "n", desc = "close agents to the left" },
        agent_right   = { "<leader>br"  , "close_right"     , mode = "n", desc = "close agents to the right" },
        agent_unused  = { "<leader>bP"  , "close_unpinned"  , mode = "n", desc = "close unpinned agents" },
        agent_hidden  = { "<leader>bi"  , "close_invisible" , mode = "n", desc = "close agents not in this native tab" },
        agent_delete  = { "<leader>bD"  , "close_panel"     , mode = "n", desc = "close agent and container" },
        panel_narrow  = { "<m-left>"    , "panel_narrow"    , mode = "n", desc = "make agent container narrower" },
        panel_widen   = { "<m-right>"   , "panel_widen"     , mode = "n", desc = "make agent container wider" },
        panel_shorter = { "<m-down>"    , "panel_shorter"   , mode = "n", desc = "make agent container shorter" },
        panel_taller  = { "<m-up>"      , "panel_taller"    , mode = "n", desc = "make agent container taller" },
        panel_zoom    = { "<a-z>"       , "panel_zoom"      , mode = "n", desc = "toggle agent container zoom" },
        panel_zoom_t  = { "<a-z>"       , "panel_zoom"      , mode = "t", desc = "toggle agent container zoom" },
        -- Navigate windows in terminal mode. Only active when:
        -- * layout is not "float"
        -- * there is another window in the direction
        -- With the default layout of "right", only `<c-h>` will be mapped
        nav_left      = { "<c-h>", "nav_left"  , expr = true, desc = "navigate to the left window" },
        nav_down      = { "<c-j>", "nav_down"  , expr = true, desc = "navigate to the below window" },
        nav_up        = { "<c-k>", "nav_up"    , expr = true, desc = "navigate to the above window" },
        nav_right     = { "<c-l>", "nav_right" , expr = true, desc = "navigate to the right window" },
      },
      ---@type fun(dir:"h"|"j"|"k"|"l")?
      --- Function that handles navigation between windows.
      --- Defaults to `vim.cmd.wincmd`. Used by the `nav_*` keymaps.
      nav = nil,
    },
    ---@class sidekick.cli.Mux
    ---@field backend? "tmux"|"zellij" Multiplexer backend to persist CLI sessions
    mux = {
      backend = vim.env.ZELLIJ and "zellij" or "tmux", -- default to tmux unless zellij is detected
      enabled = false,
      -- terminal: new sessions will be created for each CLI tool and shown in a Neovim terminal
      -- window: when run inside a terminal multiplexer, new sessions will be created in a new tab
      -- split: when run inside a terminal multiplexer, new sessions will be created in a new split
      -- NOTE: zellij only supports `terminal`
      create = "terminal", ---@type "terminal"|"window"|"split"
      split = {
        vertical = true, -- vertical or horizontal split
        size = 0.5, -- size of the split (0-1 for percentage)
      },
      -- max lines to capture when dumping a multiplexer pane for scrollback support
      -- more lines means slower loading of the scrollback
      dump = 2000,
    },
    --- Scrollback settings for direct terminal sessions.
    --- Normal mode uses the live colored terminal buffer by default, so agent output
    --- remains visible. Enable snapshots only when stable historical text is more
    --- important than live output and terminal colors.
    ---@class sidekick.cli.ScrollbackOpts
    ---@field enabled? boolean Opt in to stable plain-text snapshots for direct terminal sessions
    ---@field dump? integer Max lines to capture when snapshotting terminal scrollback (default 2000)
    ---@field limit? integer Scrollback lines to retain in the live terminal buffer (1-100000, default 5000)
    scrollback = {
      enabled = false,
      dump = 2000,
      limit = 5000,
    },
    --- Limits for content returned only when an agent follows a running-agent reference.
    --- The reference sent to the target contains no conversation content.
    ---@class sidekick.cli.AgentReference
    ---@field max_lines integer Maximum terminal lines returned by an on-demand query
    ---@field max_bytes integer Maximum terminal bytes returned by an on-demand query
    ---@field context_lines integer Maximum recent output lines embedded on a handover with context
    ---@field max_messages integer Maximum recent provider messages requested by an on-demand query
    ---@field timeout_ms integer Maximum time spent querying a provider
    agent_reference = {
      max_lines = 2000,
      max_bytes = 256 * 1024,
      -- max recent output lines embedded into the reference file when a handover
      -- includes context (0 disables the interactive context choice)
      context_lines = 100,
      max_messages = 100,
      timeout_ms = 2000,
    },
    --- Actual cli tool config is loaded from the runtime path `sk/cli/{tool}.lua` and merged with the config below.
    --- For default configs, see https://github.com/DDGRCF/sidekick.nvim/tree/main/sk/cli
    ---@type table<string, sidekick.cli.Config|{}>
    tools = {
      antigravity = {},
      claude      = {},
      codex       = {},
      copilot     = {},
      crush       = {},
      cursor      = {},
      devin       = {},
      grok        = {},
      omp         = {},
      opencode    = {},
      pi          = {},
    },
    --- Add custom context. See `lua/sidekick/cli/context/init.lua`
    ---@type table<string, sidekick.context.Fn>
    context = {},
    ---@type table<string, sidekick.Prompt|string|fun(ctx:sidekick.context.ctx):(string?)>
    prompts = {
      changes         = "Can you review my changes?",
      diagnostics     = "Can you help me fix the diagnostics in {file}?\n{diagnostics}",
      diagnostics_all = "Can you help me fix these diagnostics?\n{diagnostics_all}",
      document        = "Add documentation to {function|line}",
      explain         = "Explain {this}",
      fix             = "Can you fix {this}?",
      optimize        = "How can {this} be optimized?",
      review          = "Can you review {file} for any issues or improvements?",
      tests           = "Can you write tests for {this}?",
      -- simple context prompts
      buffers         = "{buffers}",
      file            = "{file}",
      git_diff        = "{git_diff}",
      git_status      = "{git_status}",
      line            = "{line}",
      position        = "{position}",
      quickfix        = "{quickfix}",
      selection       = "{selection}",
      ["function"]    = "{function}",
      class           = "{class}",
      treesitter_scope = "{treesitter_scope}",
    },
    -- preferred picker for selecting files
    ---@alias sidekick.picker "snacks"|"telescope"|"fzf-lua"
    picker = "snacks", ---@type sidekick.picker
  },
  copilot = {
    -- track copilot's status with `didChangeStatus`
    status = {
      enabled = true,
      level = vim.log.levels.WARN,
      -- set to vim.log.levels.OFF to disable notifications
      -- level = vim.log.levels.OFF,
    },
  },
  ui = {
    icons = {
      nes               = " ",
      attached          = " ",
      started           = " ",
      installed         = " ",
      missing           = " ",
      external_attached = "󰖩 ",
      external_started  = "󰖪 ",
      terminal_attached = " ",
      terminal_started  = " ",
      unread            = "• ",
      fork              = "↗ ",
      pin               = "󰐃 ",
      close             = " ",
    },
  },
  debug = false, -- enable debug logging
}
```

<!-- config:end -->

</details>

## ✏️ Next Edit Suggestions (NES)

Copilot NES requests run automatically when you leave insert mode,
modify text in normal mode, or after applying an edit.

<!-- api_nes:start -->

<table><tr><th>Cmd</th><th>Lua</th></tr>
<tr><td><code>:Sidekick nes accept</code> Accept the edit hunk under the cursor.
</td><td>


```lua
---@return boolean accepted
require("sidekick.nes").accept()
```

</td></tr>
<tr><td><code>:Sidekick nes apply</code> Apply active text edits
</td><td>


```lua
---@return boolean applied
require("sidekick.nes").apply()
```

</td></tr>
<tr><td><code>:Sidekick nes clear</code> Clear all active edits
</td><td>


```lua
require("sidekick.nes").clear()
```

</td></tr>
<tr><td><code>:Sidekick nes disable</code>
</td><td>


```lua

require("sidekick.nes").disable()
```

</td></tr>
<tr><td><code>:Sidekick nes enable</code>
</td><td>


```lua
---@param enable? boolean
require("sidekick.nes").enable(enable)
```

</td></tr>
<tr><td> Check if any edits are active in the current buffer
</td><td>


```lua
require("sidekick.nes").have()
```

</td></tr>
<tr><td><code>:Sidekick nes jump</code> Jump to the start of the active edit
</td><td>


```lua
---@return boolean jumped
require("sidekick.nes").jump()
```

</td></tr>
<tr><td><code>:Sidekick nes next</code> Jump to the next active edit hunk, wrapping at the end.
</td><td>


```lua
---@return boolean jumped
require("sidekick.nes").next()
```

</td></tr>
<tr><td><code>:Sidekick nes prev</code> Jump to the previous active edit hunk, wrapping at the beginning.
</td><td>


```lua
---@return boolean jumped
require("sidekick.nes").prev()
```

</td></tr>
<tr><td><code>:Sidekick nes preview</code> Open the active edits in a side-by-side floating diff.
</td><td>


```lua
---@return boolean opened
require("sidekick.nes").preview()
```

</td></tr>
<tr><td><code>:Sidekick nes reject</code> Reject the edit hunk under the cursor.
</td><td>


```lua
---@return boolean rejected
require("sidekick.nes").reject()
```

</td></tr>
<tr><td><code>:Sidekick nes review</code> Toggle the side-by-side review preview, falling back to a compact summary.
</td><td>


```lua
---@return boolean shown
require("sidekick.nes").review()
```

</td></tr>
<tr><td>
</td><td>


```lua
---@param buf? integer
---@return sidekick.NesReviewItem[]
require("sidekick.nes").review_items(buf)
```

</td></tr>
<tr><td>
</td><td>


```lua
---@param buf? integer
---@return {edits:integer,hunks:integer,current:integer?}
require("sidekick.nes").summary(buf)
```

</td></tr>
<tr><td><code>:Sidekick nes toggle</code>
</td><td>


```lua

require("sidekick.nes").toggle()
```

</td></tr>
<tr><td><code>:Sidekick nes update</code> Request new edits from the LSP server (if any)
</td><td>


```lua
---@param ev? vim.api.keyset.create_autocmd.callback_args
require("sidekick.nes").update(ev)
```

</td></tr>
</table>

<!-- api_nes:end -->

## 🤖 AI CLI Integration

Sidekick runs every AI agent in an independent session and terminal buffer, including
multiple agents of the same type. A native Neovim tabpage gets one shared, movable
agent container; the tabs inside it switch buffers without opening more
windows. Tabs show tool names by default, with optional per-tool icons and configurable
separators. When the container is narrow, inactive tabs are hidden around the active tab
and the hidden counts are shown. The active agent receives prompts first, so normal
send/prompt actions do not ask for a target again.

**Agent logos.** When installing or updating Sidekick with lazy.nvim in a local
Linux Kitty session, the plugin automatically sets up the bundled icons. Open a
fresh Kitty instance to see them. No separate download or command is needed.
Set `build = false` in the lazy.nvim plugin spec to opt out before installation.
SSH sessions skip automatic setup. For other plugin managers on Linux with Kitty,
use `:Sidekick icons install`. Check the installation with `:Sidekick icons status`.
The offline installer uses the bundled Sidekick Icons
font for your user and appends two lines to `kitty.conf`:

```conf
symbol_map U+F5000-U+F5008 Sidekick Icons
env SIDEKICK_ICONS=1
```

Only those nine glyphs use the new font. Other terminals can install
`assets/agent-icons/SidekickIcons.ttf` and set `SIDEKICK_ICONS=1` after configuring
font fallback. Remove the two lines to revert in Kitty. Explicit
`cli.win.tabs.icons` entries take precedence. Crush and OMP keep their existing
icons. The monochrome marks are adapted from Lobe Icons under the MIT license.

Use `:Sidekick cli new [tool]` to start another agent and `:Sidekick cli switch` (or
`<a-s>`) for fuzzy tab selection. Add `filter=attention` to jump directly to agents
that are unread, waiting for input, or failed; command-line completion lists every
available filter. Tab status is `○` idle, `◌` starting, `●` working, `◐` waiting,
`✓` done, and `!` error. Background output gets an unread marker until the agent is
viewed. The container can move between left, right, top, bottom, and float layouts and
can be resized at runtime.

Sidekick notifies when a background agent starts waiting or exits with an error. Done
notifications are disabled by default because generic status adapters infer completion
from a quiet-output timeout. Configure individual states with `cli.status.notify`, or
set it to `false` to disable all agent-status notifications.

Use `:Sidekick cli sessions` or `:Sidekick cli attach` to search local, detached, App and saved sessions.
The current directory appears first. Snacks provides previews and multi-selection. The native picker opens one entry at a time.
Use `:Sidekick cli workspace list` to browse directories, `workspace select /path` to pick individual conversations,
or `workspace history` to include up to 100 recent provider records for the current directory on demand.
`workspace restore /path` accepts a directory without changing your existing tab's working directory.
`--project` includes the Git root and descendants (the current directory tree outside Git).
`--all` includes every workspace. `workspace clear` only clears saved layout entries in the current directory.
Provider transcripts and live agents remain available.

App sessions use the local Bridge control socket with owner-only permissions. Set `SIDEKICK_BRIDGE_SOCKET`
to override the default path. Update both the plugin and Bridge for live RPC support.
The shared view starts read-only and receives the latest 40 messages and streaming updates.
On reconnect, Sidekick requests messages after the last verified message. If that message has changed, it reloads the latest 40 messages.
Press `<CR>` on a tool result to inspect its output (up to 128 KiB).
Press `i` to confirm shared input, `t` to request an idle conversation handoff, `r` to reconnect, or `q` to detach.
Approvals remain in the App. A native handoff stops the original runner after checking the target.
If opening fails, the Bridge attempts to resume the original conversation. Sharing leaves the runner in place.

Agent workspaces are saved automatically. By default, restore is scoped to agents whose working directory exactly matches
Neovim's current directory. Sessions from other directories remain saved. Manual restore also includes persisted Bridge/App RPC
session records for that directory, even when the conversation was never opened in a Neovim panel. A conversation whose
App RPC process is still alive is skipped instead of being resumed twice.
When no agent is running and a saved workspace exists,
the normal CLI selector and the empty agent switcher offer actions to start a new agent or resume.
During restore,
Sidekick first reattaches a live tmux/zellij session; if the process is gone, it starts
the tool's native resume command in a new terminal. Set `cli.workspace.autorestore = true`
to reopen conversations left in this directory's panels at the last normal exit. Startup skips unused terminals
and older history. After upgrading from a version without exit records, use `:Sidekick cli workspace select`
to reopen an older conversation. Automatic verification failures stay quiet. Manual restore reports failures
without opening placeholder tabs. Use `:Sidekick cli workspace save|restore|status|clear`
to manage the snapshot explicitly. Exact provider conversation IDs can be supplied by a tool's
`resume` adapter. Antigravity, Claude, Codex, Cursor, Crush, Grok Build, and OpenCode include exact discovery adapters;
Copilot and Pi receive a Sidekick-managed UUID at launch, while Oh My Pi reports its provider-generated
session ID through a bundled extension. Multiple agents of the same type can therefore be restored without
relying on a provider's “latest conversation” shortcut.
Oh My Pi also uses its native `--fork <id>` command for Sidekick forks, with a separate tracking file for
the child conversation; `--continue`, exact resume, and in-TUI session switches remain trackable as well.
Crush resumes with its exact session UUID when the running process exposes it or its data directory contains
one session; ambiguous databases are left unavailable instead of guessing. Its current CLI does not expose
a native conversation-fork API, so Sidekick keeps fork unavailable instead of cloning or reusing the parent session.
If no stable ID is available, Sidekick reports that agent as failed instead of
substituting a latest session or interactive browser.

The agent switcher uses Snacks automatically when available. Its live preview follows
local terminal output without polling and periodically refreshes multiplexer output. The
preview header shows status, context usage when the provider exposes it, directory,
backend, and fork availability. Search indexes `@tool`, `#status`, `%project`, worktree
branch, and known changed files when that metadata is available.

Press `<A-t>` to cycle through All, Open, Working, Done, Errors, New (unread output),
Attention (unread, waiting, or error), and Pinned views. Picker actions include open
(`<CR>`), fork (`<C-f>`), pin (`<C-p>`), rename (`<C-r>`), close (`<C-x>`), mark read
(`<C-a>`), and clean completed agents (`<C-d>`); `<Esc>` closes or cancels a rename.
If Snacks is unavailable or `cli.agent_picker.provider = "native"`, Sidekick falls back
to a filtered two-step `vim.ui.select` agent/action menu and shows the active filter in
its prompt.

<!-- api_cli:start -->

<table><tr><th>Cmd</th><th>Lua</th></tr>
<tr><td><code>:Sidekick cli attach</code> Attach to a live background session by session id, or open the picker.

A session running in the multiplexer but not attached to this editor shows
up with a "detached" marker; `:Sidekick cli attach <sid>` (or `<CR>` on it
in the picker) reattaches the nvim client to the existing process.

```vim
:Sidekick cli attach            " open the agent picker
:Sidekick cli attach <sid>      " attach that exact session
```
</td><td>


```lua
---@param opts? {id?:string, cwd?:string}
require("sidekick.cli").attach(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli close</code>
</td><td>


```lua
---@param opts? sidekick.cli.Hide
---@overload fun(name: string)
require("sidekick.cli").close(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli detach</code> Detach a session from this editor without stopping the agent.

For a mux-backed session this drops the nvim client and the agent keeps
running in the background (reattach with `:Sidekick cli attach`). For a
plain terminal this hides the panel while Neovim stays open. An App
view disconnects without stopping the RPC process.

```vim
:Sidekick cli detach            " detach the active agent
:Sidekick cli detach <sid>      " detach that session
```
</td><td>


```lua
---@param opts? {id?:string, cwd?:string}
require("sidekick.cli").detach(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli focus</code> Toggle focus of the active agent container if it is already open.
</td><td>


```lua
---@param opts? sidekick.cli.Show
---@overload fun(name: string)
require("sidekick.cli").focus(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli fork</code> Fork the active agent's native conversation into a new independent agent.
</td><td>


```lua
---@param opts? sidekick.cli.ForkOpts
require("sidekick.cli").fork(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli hide</code>
</td><td>


```lua
---@param opts? sidekick.cli.Hide
---@overload fun(name: string)
require("sidekick.cli").hide(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli kill</code> Kill a session's agent process for good, attached or not.

Killing a live background session is destructive: confirm before the
multiplexer session is destroyed. `:Sidekick cli kill` without an id
refuses to run rather than guessing which agent you meant.

```vim
:Sidekick cli kill <sid>        " confirm, then kill
```
</td><td>


```lua
---@param opts? {id?:string, force?:boolean}
require("sidekick.cli").kill(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli move</code> Move the shared agent container.
</td><td>


```lua
---@param opts? "left"|"right"|"top"|"bottom"|"float"|{layout?:"left"|"right"|"top"|"bottom"|"float"}
require("sidekick.cli").move(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli new</code> Start a new independent agent, even when the same tool is already running.
</td><td>


```lua
---@param opts? {name?:string,focus?:boolean,cwd?:string}
require("sidekick.cli").new(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli next</code> Select the next agent tab.
</td><td>


```lua
require("sidekick.cli").next()
```

</td></tr>
<tr><td><code>:Sidekick cli prev</code> Select the previous agent tab.
</td><td>


```lua
require("sidekick.cli").prev()
```

</td></tr>
<tr><td><code>:Sidekick cli prompt</code> Select a prompt to send
</td><td>


```lua
---@param opts? sidekick.cli.Prompt|{cb:nil}
---@overload fun(cb:fun(msg?:string))
require("sidekick.cli").prompt(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli reference</code> Reference another running agent in the current agent without copying its conversation.
The target receives a small file reference containing the source agent and session ids,
plus a command it can use to query that live agent when needed.
By default, `<a-a>` opens the source picker in terminal mode and `<leader>ba`
opens it in normal mode. The current panel agent is always the default target.
</td><td>


```lua
---@param opts? sidekick.cli.AgentReferenceOpts
require("sidekick.cli").reference(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli rename</code> Rename the active agent tab.
</td><td>


```lua
---@param opts? string|{title?:string}
require("sidekick.cli").rename(opts)
```

</td></tr>
<tr><td> Render a message template or prompt
</td><td>


```lua
---@param opts? sidekick.cli.Message|string
require("sidekick.cli").render(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli resize</code> Resize or reposition the active agent container.
</td><td>


```lua
---@param opts? {width?:integer,height?:integer,row?:integer,col?:integer}
require("sidekick.cli").resize(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli select</code> Start or attach to a CLI tool
</td><td>


```lua
---@param opts? sidekick.cli.Select|{cb:nil}|{focus?:boolean,cwd?:string}
---@overload fun(cb:fun(state?:sidekick.cli.State))
require("sidekick.cli").select(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli send</code> Send a message or prompt to a CLI
</td><td>


```lua
---@param opts? sidekick.cli.Send
---@overload fun(msg:string)
require("sidekick.cli").send(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli sessions</code> Pick a live, detached, App or saved session. Use `--project` to limit
the list to the current Git project. App views start read-only. Use
`i` to share input, `t` to take over an idle conversation, or `q` to detach.
</td><td>


```lua
---@param opts? {cwd?:string}
require("sidekick.cli").sessions(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli show</code>
</td><td>


```lua
---@param opts? sidekick.cli.Show
---@overload fun(name: string)
require("sidekick.cli").show(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli status</code> Dump the scanned terminal tail with the activity markers used for
status detection, so they can be verified against a live screen.
</td><td>


```lua
require("sidekick.cli").status()
```

</td></tr>
<tr><td><code>:Sidekick cli switch</code> Fuzzy-select an agent tab in the current Sidekick container.
Use `filter = "attention"` to show only unread, waiting, or failed agents.
From the command line, use `:Sidekick cli switch filter=attention`.
</td><td>


```lua
---@param opts? {filter?:sidekick.cli.AgentFilter}
require("sidekick.cli").switch(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli sync</code> Re-read bufferline.nvim-style global keymaps for agent tabs.
</td><td>


```lua
require("sidekick.cli").sync()
```

</td></tr>
<tr><td><code>:Sidekick cli toggle</code>
</td><td>


```lua
---@param opts? sidekick.cli.Show
---@overload fun(name: string)
require("sidekick.cli").toggle(opts)
```

</td></tr>
<tr><td><code>:Sidekick cli workspace</code> Save or restore persistent agent conversations and panel layout.
Restore defaults to the current directory. Pass a directory, `--project`
(Git root and descendants) or `--all`. Use `select` to choose sessions.
Clear affects saved layout records only, not provider transcripts.

```vim
:Sidekick cli workspace save
:Sidekick cli workspace list
:Sidekick cli workspace history
:Sidekick cli workspace select
:Sidekick cli workspace restore
:Sidekick cli workspace restore --project
:Sidekick cli workspace restore /path/to/project
:Sidekick cli workspace status
:Sidekick cli workspace clear
```
</td><td>


```lua
---@param action "save"|"restore"|"status"|"clear"|"list"|"select"|"history"
---@param opts? {cwd?:string,scope?:string}
require("sidekick.cli").workspace(action, opts)
```

</td></tr>
<tr><td><code>:Sidekick cli zoom</code> Toggle maximized/normal size for the agent container.
</td><td>


```lua
require("sidekick.cli").zoom()
```

</td></tr>
</table>

<!-- api_cli:end -->

### Prompts & Context

Sidekick comes with a set of predefined prompts that you can use with your AI tools.
You can also use context variables in your prompts to include information about the
current file, selection, diagnostics, and more.

<img width="1431" height="723" alt="image" src="https://github.com/user-attachments/assets/652867ec-f34e-4036-9b0b-8a4817cc8722" />

<details><summary><strong>Available Prompts</strong></summary>

- **changes**: `Can you review my changes?`
- **diagnostics**: `Can you help me fix the diagnostics in {file}?\n{diagnostics}`
- **diagnostics_all**: `Can you help me fix these diagnostics?\n{diagnostics_all}`
- **document**: `Add documentation to {position}`
- **explain**: `Explain {this}`
- **fix**: `Can you fix {this}?`
- **optimize**: `How can {this} be optimized?`
- **review**: `Can you review {file} for any issues or improvements?`
- **tests**: `Can you write tests for {this}?`
- **quickfix**: `{quickfix}` (current quickfix entries).

</details>

<details><summary><strong>Available Context Variables</strong></summary>

- `{buffers}`: A list of all open buffers.
- `{file}`: The current file path.
- `{position}`: The cursor position in the current file.
- `{line}`: The current line.
- `{selection}`: The visual selection.
- `{diagnostics}`: The diagnostics for the current buffer.
- `{diagnostics_all}`: All diagnostics in the workspace.
- `{quickfix}`: The current quickfix list, including title and formatted items.
- `{git_diff}`: Unstaged and staged Git changes for the current working tree.
- `{git_status}`: The current branch and modified file list from Git.
- `{function}`: The function at cursor (Tree-sitter) - returns location like `function foo @file:10:5`.
- `{class}`: The class/struct at cursor (Tree-sitter) - returns location.
- `{treesitter_scope}`: The outermost containing function, class, interface, or struct with full source and line numbers.
- `{this}`: A special context variable. If the current buffer is a file, it resolves to `{position}`. Otherwise, it resolves to the literal string "this" and appends the current `{selection}` to the prompt.

</details>

### Snacks.nvim Picker Integration

The Sidekick agent switcher uses [snacks.nvim](https://github.com/folke/snacks.nvim)
automatically; no extra Snacks configuration is needed for it. The example below is a
separate integration for sending selections from any other Snacks picker—such as files,
grep results, or search results—to the active Sidekick agent.

<details><summary>Example Snacks picker configuration</summary>

<!-- snacks_picker:start -->

```lua
{
  -- This extends an existing Snacks installation; it does not install Snacks.
  "folke/snacks.nvim",
  optional = true,
  opts = {
    picker = {
      actions = {
        sidekick_send = function(...)
          return require("sidekick.cli.picker.snacks").send(...)
        end,
      },
      win = {
        input = {
          keys = {
            ["<a-a>"] = {
              "sidekick_send",
              mode = { "n", "i" },
              desc = "Send selection to Sidekick",
            },
          },
        },
      },
    },
  },
}
```

<!-- snacks_picker:end -->

With this configuration, pressing `<A-a>` in any Snacks picker sends the selected items
to the current AI CLI session. Because the spec is marked `optional`, it extends an
existing Snacks installation and does not install Snacks by itself. The integration
automatically handles:

- File selections with full paths
- Grep results with line numbers and positions
- Multiple selections (sends all selected items)
- Position ranges for precise context

</details>

### CLI Keymaps

You can customize or disable any CLI-window mapping with `cli.win.keys`. The defaults are
grouped below; terminal mode is used unless another mode is stated.

- Session controls: `<C-b>` opens the buffer picker, `<C-f>` opens the file picker,
  `<C-p>` inserts a prompt/context, `<A-a>` references another agent, and `<A-f>` forks
  the current conversation.
- Window controls: `<C-.>` hides the container, `<C-z>` returns to the previous window
  without hiding it, and `<C-h/j/k/l>` navigates to another window when one exists.
  In normal mode, `q` and `<C-q>` hide the container; in terminal mode, `<C-q>` enters
  normal mode.
- Agent navigation in normal mode: `<S-h>`/`[b` and `<S-l>`/`]b` select the previous or
  next agent; `[B` and `]B` reorder tabs; `<a-s>` or `<c-g>` (terminal mode) opens the agent switcher;
  `<leader>bb` or leader + backtick returns to the previously active agent.
- Agent actions in normal mode: `<leader>ba` references, `<leader>bf` forks,
  `<leader>bp` pins, and `<leader>bd` closes the current agent. `<leader>bo`,
  `<leader>bl`, `<leader>br`, `<leader>bP`, `<leader>bi`, and `<leader>bD` close other,
  left, right, unpinned, invisible, or current-agent-plus-container targets respectively.
- Resize in normal mode with `<M-Left>`, `<M-Right>`, `<M-Down>`, and `<M-Up>`.
- In terminal normal mode, `<CR>` sends Enter to the terminal and returns to terminal
  input mode.

<details><summary>Example of how to override the default keymaps
</summary>

```lua
{
  "DDGRCF/sidekick.nvim",
  opts = {
    cli = {
      win = {
        keys = {
          -- override the default hide keymap
          hide_n = { "<leader>q", "hide", mode = "n" },
          -- add a new keymap to say hi
          say_hi = {
            "<c-h>",
            function(t)
              t:send("hi!")
            end,
          },
        },
      },
    },
  },
}
```

</details>

### macOS Alt keys

Every default `<m-…>` keymap (`<m-u>`/`<m-d>` scroll, `<m-a>` reference, `<m-f>` fork,
`<a-z>` zoom, `<m-left>`/`<m-right>`/`<m-up>`/`<m-down>` panel resize) needs the terminal to send
`Option` as `ESC` (Alt). macOS only does that when the terminal is configured for it.

Neovim must also see `macmeta` enabled — that is the `Option` → `Alt` gate on macOS builds,
and `:checkhealth sidekick` reports it when it is off.

| Terminal | Setting |
| -------- | ------- |
| Ghostty | `macos-option-as-alt = true` in `~/.config/ghostty/config` (defaults to `true` only on US layouts) |
| kitty | `macos_option_as_alt yes` in `~/.config/kitty/kitty.conf` |
| WezTerm | `config.send_composed_key_when_left_alt_is_pressed = false` |
| iTerm2 | Profiles → Keys → Left Option key: `Esc+` |
| Alacritty | `[window] option_as_alt = "Both"` (macOS builds only) |
| Terminal.app | Profiles → Keyboard → `Use Option as Meta key` |

Without it, `Option` sends a unicode character instead of the Alt escape prefix, so those
keymaps never fire. If you cannot change the terminal, rebind the panel keys to a
multiplexer-safe alternative — see the keymap example above.

> [!NOTE]
> Alt keys collide with the multiplexer in some layouts: zellij binds `Alt j`/`Alt k` to
> `MoveFocus`, so avoid `Alt` + `hjkl` for Sidekick keymaps when running zellij.

### Default CLI tools

Sidekick preconfigures popular AI CLIs. Run `:checkhealth sidekick` to see which ones are installed.

<!-- providers:start -->

| Tool | Description | Installation | Resume | Fork | Continue | Managed session |
| ---- | ----------- | ------------ | :----: | :--: | :------: | :-------------: |
| [`antigravity`](https://antigravity.google/download#antigravity-cli) | Google Antigravity CLI | curl -fsSL https://antigravity.google/cli/install.sh \| bash | yes | yes | yes | - |
| [`claude`](https://github.com/anthropics/claude-code) | Claude Code CLI | See [Claude Code docs](https://code.claude.com/docs/en/overview#get-started) | yes | yes | yes | - |
| [`codex`](https://github.com/openai/codex) | OpenAI Codex CLI | See [OpenAI docs](https://github.com/openai/codex) | yes | yes | yes | - |
| [`copilot`](https://github.com/github/copilot-cli) | GitHub Copilot CLI | npm install -g @githubnext/github-copilot-cli | yes | - | yes | yes |
| [`crush`](https://github.com/charmbracelet/crush) | Charm's AI assistant | See [installation](https://github.com/charmbracelet/crush) | yes | - | - | - |
| [`cursor`](https://cursor.com/cli) | Cursor CLI agent | See [Cursor docs](https://cursor.com/cli) | yes | yes | - | - |
| [`devin`](https://devin.ai) | Devin CLI | curl -fsSL https://cli.devin.ai/install.sh \| bash | yes | - | yes | - |
| [`grok`](https://github.com/xai-org/grok-build) | Grok Build CLI | curl -fsSL https://x.ai/cli/install.sh \| bash | yes | yes | - | - |
| [`omp`](https://github.com/can1357/oh-my-pi) | Oh My Pi CLI | bun install -g @oh-my-pi/pi-coding-agent | yes | yes | yes | yes |
| [`opencode`](https://github.com/anomalyco/opencode) | OpenCode CLI | npm install -g opencode | yes | yes | yes | - |
| [`pi`](https://github.com/badlogic/pi-mono) | Pi coding agent | See [installation](https://github.com/badlogic/pi-mono) | yes | yes | yes | yes |

<!-- providers:end -->

> [!TIP]
> After installing tools, restart Neovim or run `:Sidekick cli select` to see them available.

## 🚀 Commands

Sidekick provides a `:Sidekick` command that allows you to interact with the plugin
from the command line. The command is a thin wrapper around the Lua API, so you
can use it to do anything that the Lua API can do.

### Command Structure

The command structure is simple:

```
:Sidekick <module> <command> [args]
```

- `<module>`: The name of the module you want to use (e.g., `nes`, `cli`).
- `<command>`: The name of the command you want to execute.
- `[args]`: Optional arguments for the command. The arguments are parsed as a Lua
  table.

For example, to show the CLI window for the `claude` tool, you can use the
following command:

```
:Sidekick cli show name=claude
```

This is equivalent to the following Lua code:

```lua
require("sidekick.cli").show({ name = "claude" })
```

<details><summary>
<strong>Available Commands</strong></summary>

Here's a list of the available commands:

**NES (`nes`)**

- `accept`: Accept the edit hunk under the cursor.
- `apply`: Apply all active text edits.
- `clear`: Clear all active edits.
- `disable`: Disable Next Edit Suggestions.
- `enable`: Enable Next Edit Suggestions.
- `jump`: Jump to the start of the active edit.
- `next`: Jump to the next active edit hunk, wrapping at the end.
- `prev`: Jump to the previous active edit hunk, wrapping at the beginning.
- `preview`: Open the active edits in a side-by-side floating diff.
- `reject`: Reject the edit hunk under the cursor.
- `review`: Toggle the side-by-side review preview.
- `toggle`: Toggle Next Edit Suggestions.
- `update`: Request new edits from the LSP server.

**CLI (`cli`)**

- `attach`: Attach to a live background session by session id, or open the picker.
- `close`: Close the active agent tab.
- `detach`: Detach a session from this editor without stopping the agent.
- `focus`: Toggle focus of the active agent container.
- `fork`: Fork the active agent's native conversation.
- `hide`: Hide the CLI window.
- `kill`: Kill a session's agent process for good.
- `move`: Move the shared agent container.
- `new`: Start a new independent agent.
- `next` / `prev`: Select the next / previous agent tab.
- `prompt`: Select a prompt to send to the current CLI tool.
- `reference`: Reference another running agent without copying its conversation.
- `rename`: Rename the active agent tab.
- `resize`: Resize or reposition the active agent container.
- `select`: Select a CLI tool to open.
- `send`: Send a message to the current CLI tool.
- `sessions`: Search local, detached, App and saved sessions.
- `show`: Show the CLI window.
- `status`: Dump the scanned terminal tail with activity markers.
- `switch`: Fuzzy-select an agent tab in the current container.
- `sync`: Re-read bufferline.nvim-style global keymaps for agent tabs.
- `toggle`: Toggle the CLI window.
- `workspace`: `list`, `select`, `history`, `save`, `restore`, `status` or `clear` the persistent workspace.
- `zoom`: Toggle maximized/normal size for the agent container.

</details>

<details><summary>
<strong>Examples</strong></summary>

Here are some examples of how to use the `:Sidekick` command:

- Toggle the CLI window:

  ```
  :Sidekick cli toggle
  ```

  Lua equivalent:

  ```lua
  require("sidekick.cli").toggle()
  ```

- Send the visual selection to the current CLI tool:

  ```
  :'<,'>Sidekick cli send msg="{selection}"
  ```

  Lua equivalent:

  ```lua
  require("sidekick.cli").send({ msg = "{selection}" })
  ```

- Show the CLI window for the `grok` tool and focus it:

  ```
  :Sidekick cli show name=grok focus=true
  ```

  Lua equivalent:

  ```lua
  require("sidekick.cli").show({ name = "grok", focus = true })
  ```

  </details>

## 📟 Statusline Integration

Using the `require("sidekick.status")` API, you can integrate **Copilot LSP** and
**CLI sessions** in your statusline. The example displays total and attention counts,
changes color for errors/attention/working agents, and opens the current agent switcher
with an attention filter when clicked.

<details>
<summary>Example for <a href="https://github.com/nvim-lualine/lualine.nvim">lualine.nvim</a></summary>

<!-- setup_lualine:start -->

```lua
{
  "nvim-lualine/lualine.nvim",
  opts = function(_, opts)
    opts.sections = opts.sections or {}
    opts.sections.lualine_c = opts.sections.lualine_c or {}
    opts.sections.lualine_x = opts.sections.lualine_x or {}

    -- Copilot status
    table.insert(opts.sections.lualine_c, {
      function()
        return " "
      end,
      color = function()
        local status = require("sidekick.status").get()
        if status then
          return status.kind == "Error" and "DiagnosticError" or status.busy and "DiagnosticWarn" or "Special"
        end
      end,
      cond = function()
        local status = require("sidekick.status")
        return status.get() ~= nil
      end,
    })

    -- CLI session status
    table.insert(opts.sections.lualine_x, 2, {
      function()
        local status = require("sidekick.status").summary()
        local text = (" %d"):format(status.total)
        return status.attention > 0 and (text .. (" !%d"):format(status.attention)) or text
      end,
      cond = function()
        return require("sidekick.status").summary().total > 0
      end,
      color = function()
        local status = require("sidekick.status").summary()
        if status.error > 0 then
          return "SidekickCliStatusError"
        elseif status.attention > 0 then
          return "SidekickCliAttention"
        elseif status.working > 0 or status.starting > 0 then
          return "SidekickCliStatusWorking"
        end
        return "Special"
      end,
      on_click = function()
        local status = require("sidekick.status").summary()
        require("sidekick.cli").switch({ filter = status.attention > 0 and "attention" or "all" })
      end,
    })
  end,
}
```

<!-- setup_lualine:end -->

</details>

## ❓ FAQ

### Does sidekick.nvim replace Copilot's inline suggestions?

No! NES complements inline suggestions. They serve different purposes:

- **Inline completions**: Quick, as-you-type suggestions (use copilot.lua or native `vim.lsp.inline_completion`)
- **NES**: Larger refactorings and multi-line changes after you pause

You'll want both for the best experience.

### How is this different from copilot.lua or copilot.vim?

`copilot.lua` and `copilot.vim` provide **inline completions** (suggestions as you type). `sidekick.nvim` adds:

- **Next Edit Suggestions (NES)**: Multi-line refactorings and context-aware edits across your file
- **AI CLI Integration**: Built-in terminal for Claude, Codex, and other AI tools

Use them together for the complete experience!

### NES not showing suggestions?

1. Run `:checkhealth sidekick` to verify your setup
2. Check Copilot is signed in: `:LspCopilotSignIn`
3. Verify the LSP is attached: `:lua vim.print(require("sidekick.config").get_client())`
4. Try manually triggering: `:Sidekick nes update`

### CLI tools not starting?

1. Verify the tool is installed: `which claude` (or your tool name)
2. Check `:checkhealth sidekick` for tool installation status
3. Try running the tool directly in your terminal first
4. Check for errors with `:messages` after attempting to start

### Terminal sessions not persisting?

Make sure you have tmux or zellij installed and enable the multiplexer:

```lua
opts = {
  cli = {
    mux = {
      enabled = true,
      backend = "tmux", -- or "zellij"
    },
  },
}
```

### Do I need a GitHub Copilot subscription?

Yes, but only for the **NES feature** (Next Edit Suggestions). The **AI CLI integration** works independently with any configured CLI tool and doesn't require Copilot.

### Can I use this without NES, just for CLI tools?

Absolutely! Just disable NES:

```lua
opts = {
  nes = { enabled = false },
}
```

### Will this work with Neovim 0.10?

No, Neovim **>= 0.11.2** is required for the LSP features and API used by sidekick.nvim.

### How do I add my own AI tool?

Add it to the `cli.tools` configuration:

```lua
opts = {
  cli = {
    tools = {
      my_tool = {
        cmd = { "my-ai-cli", "--flag" },
        -- Optional: custom keymaps for this tool
        keys = {
          submit = { "<c-s>", function(t) t:send("\n") end },
        },
      },
    },
  },
}
```

### How do I create custom prompts?

Add them to your config:

```lua
opts = {
  cli = {
    prompts = {
      refactor = "Please refactor {this} to be more maintainable",
      security = "Review {file} for security vulnerabilities",
      custom = function(ctx)
        return "Current file: " .. ctx.buf .. " at line " .. ctx.row
      end,
    },
  },
}
```

Then use with `<leader>ap` or `:Sidekick cli prompt`.
