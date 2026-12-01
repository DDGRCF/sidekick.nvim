local Config = require("sidekick.config")

local M = {}

local start = vim.health.start or vim.health.report_start
local ok = vim.health.ok or vim.health.report_ok
local warn = vim.health.warn or vim.health.report_warn
local error = vim.health.error or vim.health.report_error

function M.check()
  start("Sidekick")

  if vim.fn.has("nvim-0.11.2") == 1 then
    ok("Using Neovim >= 0.11.2")
  else
    error("Neovim >= 0.11.2 is required")
    return
  end

  local clients = Config.get_clients()

  start("Sidekick Copilot LSP")

  local found = #clients > 0
  for name in pairs(vim.lsp.config._configs) do
    if Config.is_copilot(name) and vim.lsp.is_enabled(name) then
      ok(("Copilot LSP `%s` is enabled"):format(name))
      found = true
    end
  end
  if not found then
    error("No Copilot LSP server is enabled with `vim.lsp.enable(...)`")
  end

  local names = {} ---@type table<string,boolean>
  for _, client in ipairs(clients) do
    local cmd = vim.inspect(client.config.cmd):gsub("\\", "/")
    if cmd:find("/copilot.lua/", 0, true) then
      ok("Using `copilot.lua`'s bundled LSP server")
    elseif cmd:find("/copilot.vim/", 0, true) then
      ok("Using `copilot.vim`s bundled LSP server")
    end
    names[client.name] = true
    if client.handlers["didChangeStatus"] == require("sidekick.status").on_status then
      ok("Sidekick is handling Copilot LSP status notifications for client: " .. client.id)
    else
      error("Sidekick is not handling Copilot LSP status notifications for client: " .. client.id)
    end
  end
  if vim.tbl_count(names) > 1 then
    error("You have multiple different LSP servers running: " .. table.concat(vim.tbl_map(function(n)
      return "`" .. n .. "`"
    end, names)))
  end

  start("Sidekick AI CLI")
  if vim.o.autoread then
    ok("autoread is enabled")
  else
    warn("autoread is disabled, file changes from AI CLI tools will not be detected automatically")
  end

  if Config.cli.mux.enabled then
    ok("Terminal multiplexer integration is enabled")
  else
    ok("Terminal multiplexer integration is disabled")
  end

  for _, mux in ipairs({ "tmux", "zellij" }) do
    if vim.fn.executable(mux) == 1 then
      ok("`" .. mux .. "` is installed")
    elseif mux == Config.cli.mux.backend then
      error("Multiplexer backend `" .. mux .. "` is not installed")
    else
      ok("`" .. mux .. "` is not installed, but it's not the configured backend")
    end
  end

  if vim.fn.has("win32") == 0 then
    for _, c in ipairs({ "ps", "lsof" }) do
      if vim.fn.executable(c) == 1 then
        ok("`" .. c .. "` is installed")
      else
        warn("`" .. c .. "` is not installed, running processes and ports will not be detected")
      end
    end
  end

  if vim.fn.has("mac") == 1 then
    start("Sidekick macOS Alt Key")
    M.check_macos_alt()
  end

  start("Sidekick AI CLI Tools")
  local tools = require("sidekick.config").tools()
  local tool_names = vim.tbl_keys(tools) ---@type string[]
  table.sort(tool_names)
  for _, name in ipairs(tool_names) do
    local tool = tools[name]
    if vim.fn.executable(tool.cmd[1]) == 1 then
      ok("`" .. tool.name .. "` is installed")
    else
      warn("`" .. tool.name .. "` is not installed")
    end
  end
end

--- Which macOS terminals need the Option key explicitly configured as Alt.
--- Terminal app name -> config file and the line to add.
local macos_alt_hints = {
  ["ghostty"] = { file = "~/.config/ghostty/config", line = "macos-option-as-alt = true" },
  ["kitty"] = { file = "~/.config/kitty/kitty.conf", line = "macos_option_as_alt yes" },
  ["WezTerm"] = {
    file = "~/.config/wezterm/wezterm.lua",
    line = "config.send_composed_key_when_left_alt_is_pressed = false",
  },
  ["iTerm.app"] = {
    file = "Preferences > Profiles > Keys",
    line = "set Left Option key to Esc+",
  },
  ["Alacritty"] = {
    file = "~/.config/alacritty/alacritty.toml",
    line = '[window] option_as_alt = "Both" (macOS builds only)',
  },
  ["Apple_Terminal"] = {
    file = "Preferences > Profiles > Keyboard",
    line = "enable `Use Option as Meta key`",
  },
}

--- On macOS the Option key only acts as Alt (`<M-x>`) when the terminal is
--- configured for it. Ghostty and kitty ship it off for non-US keyboard
--- layouts, so every default Alt keymap silently does nothing.
function M.check_macos_alt()
  if vim.fn.has("mac") ~= 1 then
    return
  end

  -- `macmeta` exists on macOS builds and is the authoritative switch.
  local macmeta = pcall(function()
    return vim.o.macmeta
  end) and vim.o.macmeta or false
  if macmeta then
    ok("Option is mapped to Alt (macmeta is enabled)")
    return
  end

  local term = vim.env.TERM_PROGRAM or ""
  local hint = macos_alt_hints[term]
  local lines = {
    ("Alt keymaps (`<m-u>`, `<m-a>`, `<m-f>`, `<m-z>`, ...) may not reach Neovim because ``macmeta`` is disabled (TERM_PROGRAM=%s)"):format(
      term ~= "" and term or "unknown"
    ),
  }
  if hint then
    lines[#lines + 1] = ("Set in %s: `%s`"):format(hint.file, hint.line)
  else
    lines[#lines + 1] = "Configure your terminal so the Option key sends ESC (Alt)"
    lines[#lines + 1] = "Ghostty: `macos-option-as-alt = true`"
    lines[#lines + 1] = "kitty: `macos_option_as_alt yes`"
  end
  lines[#lines + 1] = "See https://github.com/DDGRCF/sidekick.nvim#macos-alt-keys"
  warn(lines)
end

return M
