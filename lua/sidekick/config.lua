---@class sidekick.config: sidekick.Config
local M = {}

M.ns = vim.api.nvim_create_namespace("sidekick.ui")
local derived_highlights = {} ---@type table<string,{attrs:table,custom:boolean}>

---@class sidekick.cli.StatusNotify
---@field waiting? boolean
---@field error? boolean
---@field done? boolean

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
      -- stylua: ignore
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
    -- stylua: ignore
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
    -- stylua: ignore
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
    -- stylua: ignore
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

local state_dir = vim.fn.stdpath("state") .. "/sidekick"

local config = vim.deepcopy(defaults) --[[@as sidekick.Config]]
M.augroup = vim.api.nvim_create_augroup("sidekick", { clear = true })

---@param name string
function M.state(name)
  return state_dir .. "/" .. name
end

---@param opts? sidekick.Config
function M.setup(opts)
  local base = vim.deepcopy(defaults)
  if vim.env.SIDEKICK_ICONS == "1" then
    -- Stable glyph order in assets/agent-icons/build.py. Explicit overrides win.
    local names = { "codex", "claude", "copilot", "cursor", "opencode", "antigravity", "grok", "pi", "devin" }
    for i, name in ipairs(names) do
      base.cli.win.tabs.icons[name] = vim.fn.nr2char(0xF5000 + i - 1)
    end
  end
  config = vim.tbl_deep_extend("force", {}, base, opts or {})

  vim.api.nvim_create_user_command("Sidekick", function(args)
    require("sidekick.commands").cmd(args)
  end, {
    range = true,
    nargs = "?",
    desc = "Sidekick",
    complete = function(_, line)
      return require("sidekick.commands").complete(line)
    end,
  })

  vim.fn.mkdir(state_dir, "p")
  require("sidekick.cli.workspace").setup()

  vim.schedule(function()
    M.set_hl()

    vim.api.nvim_create_autocmd("ColorScheme", {
      group = M.augroup,
      callback = M.set_hl,
    })

    -- Track when a window was last focused
    vim.api.nvim_create_autocmd({ "WinEnter" }, {
      group = M.augroup,
      callback = function()
        local win = vim.api.nvim_get_current_win()
        vim.w[win].sidekick_visit = vim.uv.hrtime()
      end,
    })

    if M.nes.enabled ~= false then
      require("sidekick.nes").enable()
    end

    require("sidekick.status").setup()

    M.validate("cli.win.layout", { "float", "left", "bottom", "top", "right" })
    M.validate("cli.status.quiet_ms", "number")
    if M.cli.status.native_hooks then
      require("sidekick.cli.native_hooks").setup()
    end
    if M.cli.status.notify ~= false and M.validate("cli.status.notify", "table") then
      M.validate("cli.status.notify.waiting", "boolean")
      M.validate("cli.status.notify.error", "boolean")
      M.validate("cli.status.notify.done", "boolean")
    end
    M.validate("cli.agent_picker.provider", { "auto", "snacks", "native" })
    M.validate("cli.agent_picker.preview_lines", "number")
    M.validate("cli.agent_picker.preview_bytes", "number")
    M.validate("cli.workspace.resume_timeout_ms", "number")
    M.validate("cli.workspace.restore_concurrency", "number")
    M.validate("cli.mux.backend", { "tmux", "zellij" })
    M.validate("cli.mux.create", { "terminal", "window", "split" })
    if M.cli.scrollback and type(M.cli.scrollback) == "table" then
      if M.cli.scrollback.enabled ~= nil then
        M.validate("cli.scrollback.enabled", "boolean")
      end
      if M.cli.scrollback.dump ~= nil then
        M.validate("cli.scrollback.dump", "number")
      end
      if M.cli.scrollback.limit ~= nil then
        M.validate("cli.scrollback.limit", "number")
      end
    end
    M.validate("nes.diff.show", { "always", "cursor" })
  end)
end

---@param key string
---@param t "string"|"number"|"boolean"|"table"|"function"|any[]
function M.validate(key, t)
  local value = vim.tbl_get(config, unpack(vim.split(key, "%.")))
  local err ---@type string?
  if type(t) == "table" then
    if not vim.tbl_contains(t, value) then
      err = ("Invalid value for option `opts.%s`\n- found: `%s`\n- expected: `%s`"):format(
        key,
        tostring(value),
        table.concat(vim.tbl_map(tostring, t), " | ")
      )
    end
  elseif type(value) ~= t then
    err = ("Expected `opts.%s` to be a `%s`, got `%s`"):format(key, t, type(value))
  end
  if err then
    require("sidekick.util").error(err)
    return false
  end
  return true
end

---@param client vim.lsp.Client|string
function M.is_copilot(client)
  local name = type(client) == "table" and client.name or client --[[@as string]]
  return name and name:lower():find("copilot")
end

---@param filter? vim.lsp.get_clients.Filter
---@return vim.lsp.Client[]
function M.get_clients(filter)
  return vim.tbl_filter(M.is_copilot, vim.lsp.get_clients(filter))
end

---@param buf? number
function M.get_client(buf)
  return M.get_clients({ bufnr = buf or 0 })[1]
end

---@param name string
function M.get_tool(name)
  return require("sidekick.cli.tool").get(name)
end

function M.tools()
  local ret = {} ---@type table<string, sidekick.cli.Tool>
  for name in pairs(M.cli.tools) do
    ret[name] = M.get_tool(name)
  end
  return ret
end

-- Interpolate in RGB so the panel follows light and dark colorschemes.
local function mix(a, b, weight)
  local color = 0
  for _, unit in ipairs({ 65536, 256, 1 }) do
    local x, y = math.floor(a / unit) % 256, math.floor(b / unit) % 256
    color = color + math.floor(x + (y - x) * weight + 0.5) * unit
  end
  return color
end

local function panel_highlights()
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  -- Transparent themes can still provide a solid winbar for tab contrast.
  local bg = normal.bg or vim.api.nvim_get_hl(0, { name = "WinBar", link = false }).bg
  local fg = normal.fg
  if not (vim.o.termguicolors and bg and fg) then
    return -- Respect transparent backgrounds and terminal palettes.
  end
  local accent = vim.api.nvim_get_hl(0, { name = "DiagnosticInfo", link = false }).fg or fg
  local dark = vim.o.background == "dark"
  local chat = normal.bg and mix(bg, 0, dark and 0.07 or 0.02) or nil
  local bar = mix(bg, 0, dark and 0.18 or 0.05)
  local muted = mix(bar, fg, 0.72)
  local function define(name, attrs)
    attrs.default = true
    vim.api.nvim_set_hl(0, "Sidekick" .. name, attrs)
  end
  define("Chat", { bg = chat, fg = fg })
  define("FloatBorder", { bg = chat, fg = mix(chat or bg, fg, 0.28) })
  define("FloatBorderActive", { bg = chat, fg = mix(chat or bg, accent, 0.85) })
  define("CliTab", { bg = bar, fg = muted })
  define("CliTabSeparator", { bg = bar, fg = muted })
  define("CliTabSelected", { bg = mix(bg, fg, 0.10), fg = fg, bold = true })
end

function M.set_hl()
  local function available(name, fallback)
    return vim.fn.hlexists(name) == 1 and name or fallback
  end
  local function available_surface(name, fallback)
    local attrs = vim.api.nvim_get_hl(0, { name = name, link = false })
    if attrs.bg or attrs.ctermbg then
      return name
    end
    return fallback
  end
  local function with_background(name, source, background)
    local attrs = vim.api.nvim_get_hl(0, { name = source, link = false })
    local surface = vim.api.nvim_get_hl(0, { name = background, link = false })
    for key, value in pairs(surface) do
      if key ~= "fg" and key ~= "ctermfg" and key ~= "default" then
        attrs[key] = value
      end
    end
    -- BufferLine sets default=true. Copying it would skip updates to existing decorations.
    attrs.default = nil
    attrs.bg = surface.bg or "NONE"
    attrs.ctermbg = surface.ctermbg or "NONE"

    local current = vim.api.nvim_get_hl(0, { name = name, link = false })
    local state = derived_highlights[name]
    local custom = state and state.custom or false
    if next(current) == nil then
      if custom then
        vim.api.nvim_set_hl(0, name, state.attrs)
        current = vim.api.nvim_get_hl(0, { name = name, link = false })
      else
        custom = false
      end
    elseif not custom and state and not vim.deep_equal(current, state.attrs) then
      custom = true
    elseif not state and vim.fn.hlexists(name) == 1 and next(current) ~= nil then
      custom = true
    end
    if not custom then
      vim.api.nvim_set_hl(0, name, attrs)
      current = vim.api.nvim_get_hl(0, { name = name, link = false })
    end
    derived_highlights[name] = { attrs = vim.deepcopy(current), custom = custom }
  end
  panel_highlights()
  local links = {
    DiffContext = available_surface("CursorLine", "DiffChange"),
    DiffAdd = "DiffText",
    DiffDelete = "DiffDelete",
    Sign = "Special",
    NesSummary = "Special",
    NesSummaryIcon = "Special",
    NesSummaryCount = "Title",
    NesSummaryMeta = "Comment",
    NesSign = "Special",
    NesSignAdd = "DiffAdd",
    NesSignChange = "DiffChange",
    NesSignDelete = "DiffDelete",
    Chat = "NormalFloat",
    FloatBorder = available("FloatBorder", "WinSeparator"),
    FloatBorderActive = "DiagnosticInfo",
    FloatTitle = available("FloatTitle", "Title"),
    CliMissing = "DiagnosticError",
    CliAttached = "Special",
    CliDetached = "Comment",
    CliStarted = "DiagnosticWarn",
    CliInstalled = "DiagnosticOk",
    CliUnavailable = "DiagnosticError",
    CliStatusIdle = "Comment",
    CliStatusStarting = "DiagnosticInfo",
    CliStatusWorking = "DiagnosticOk",
    CliStatusWaiting = "DiagnosticHint",
    CliStatusDone = "DiagnosticOk",
    CliStatusError = "DiagnosticError",
    CliStatusDetached = "Comment",
    CliAttention = "DiagnosticInfo",
    CliTitle = "Comment",
    CliClose = "Comment",
    CliPin = "Special",
    CliTool = "Special",
    CliToolAntigravity = "Special",
    CliToolClaude = "Constant",
    CliToolCodex = "String",
    CliToolCopilot = "Statement",
    CliToolCrush = "Type",
    CliToolCursor = "Function",
    CliToolGrok = "Keyword",
    CliToolOmp = "Number",
    CliToolOpencode = "PreProc",
    CliToolPi = "Number",
    LocDelim = "Delimiter",
    LocFile = "@markup.link",
    LocNum = "@attribute",
    LocRow = "SidekickLocDelim",
    LocCol = "SidekickLocDelim",
  }
  for from, to in pairs(links) do
    vim.api.nvim_set_hl(0, "Sidekick" .. from, { link = to, default = true })
  end
  local tabs = {
    CliTab = available("BufferLineBackground", "TabLine"),
    CliTabSelected = available("BufferLineBufferSelected", "TabLineSel"),
    CliTabSeparator = available("BufferLineSeparator", "TabLineFill"),
  }
  for from, to in pairs(tabs) do
    vim.api.nvim_set_hl(0, "Sidekick" .. from, { link = to, default = true })
  end

  -- Keep semantic tab decorations on the same surface as their tab. The
  -- original groups remain foreground-only for pickers and other contexts.
  for from in pairs(links) do
    local decoration = from:match("^Cli(.+)$")
    if decoration then
      local source = "SidekickCli" .. decoration
      -- Comment can be identical to the tab background in light tab bars.
      local plain = decoration == "Title" or decoration == "Close" or decoration == "StatusIdle"
      with_background("SidekickCliTab" .. decoration, plain and "SidekickCliTab" or source, "SidekickCliTab")
      local selected = plain and "SidekickCliTabSelected" or source
      with_background("SidekickCliTabSelected" .. decoration, selected, "SidekickCliTabSelected")
    end
  end
end

setmetatable(M, {
  __index = function(_, key)
    return config[key]
  end,
})

return M
