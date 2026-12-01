--- Idempotent installer for agent-native lifecycle hooks. The installer only
--- merges Sidekick's bridge command and preserves unrelated user hooks.
local M = {}

local EVENTS = { "UserPromptSubmit", "PermissionRequest", "Stop", "SessionStart", "SessionEnd" }
local AGY_EVENTS = { "SessionStart", "PreInvocation", "PostInvocation", "Stop" }

local function read_json(path)
  local fd = io.open(path, "r")
  if not fd then
    return {}
  end
  local raw = fd:read("*a")
  fd:close()
  local ok, data = pcall(vim.json.decode, raw ~= "" and raw or "{}")
  return ok and type(data) == "table" and data or {}
end

local function write_json(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  if vim.uv.fs_stat(path) and not vim.uv.fs_stat(path .. ".sidekick.bak") then
    pcall(vim.uv.fs_copyfile, path, path .. ".sidekick.bak")
  end
  local tmp = path .. ".tmp." .. vim.fn.getpid()
  local fd = assert(io.open(tmp, "w"))
  fd:write(vim.json.encode(data) .. "\n")
  fd:close()
  assert(vim.uv.fs_rename(tmp, path))
end

local function bridge_path()
  return vim.api.nvim_get_runtime_file("scripts/sidekick-event-bridge", false)[1]
end

local function state_bin(home)
  local state = vim.env.XDG_STATE_HOME
  if type(state) ~= "string" or state == "" then
    state = home .. "/.local/state"
  end
  return state .. "/nvim/sidekick/bin"
end

local function install_script(source, dir, name)
  if not source or source == "" then
    error("missing " .. name)
  end
  vim.fn.mkdir(dir, "p")
  local target = dir .. "/" .. name
  if vim.fs.normalize(source) == vim.fs.normalize(target) then
    return target
  end
  local ok, err = vim.uv.fs_copyfile(source, target)
  if not ok then
    error(err or ("failed to copy " .. name))
  end
  vim.fn.setfperm(target, "rwxr-xr-x")
  return target
end

local function handler(command)
  return { type = "command", command = command, timeout = 5 }
end

local function merge_command(entries, command, make)
  entries = type(entries) == "table" and entries or {}
  for _, entry in ipairs(entries) do
    local hooks = type(entry) == "table" and entry.hooks or nil
    if type(hooks) == "table" then
      for _, h in ipairs(hooks) do
        if type(h) == "table" and type(h.command) == "string" and h.command:find("sidekick-event-bridge", 1, true) then
          h.type = "command"
          h.command = command
          h.timeout = h.timeout or 5
          return entries, true
        end
      end
    end
  end
  entries[#entries + 1] = make(command)
  return entries, true
end

local function install_claude_format(path, command, root_key)
  local data = read_json(path)
  local root = root_key and (type(data[root_key]) == "table" and data[root_key] or {}) or data
  if root_key then
    data[root_key] = root
  end
  for _, event in ipairs(EVENTS) do
    root[event] = merge_command(root[event], command, function(cmd)
      return { matcher = "", hooks = { handler(cmd) } }
    end)
  end
  write_json(path, data)
end

local function install_agy(path, command)
  local data = read_json(path)
  local root = type(data.sidekick) == "table" and data.sidekick or {}
  data.sidekick = root
  for _, event in ipairs(AGY_EVENTS) do
    local entries = type(root[event]) == "table" and root[event] or {}
    local found = false
    for _, h in ipairs(entries) do
      if type(h) == "table" and type(h.command) == "string" and h.command:find("sidekick-event-bridge", 1, true) then
        h.command = command
        h.type = "command"
        h.timeout = h.timeout or 5
        found = true
      end
    end
    if not found then
      entries[#entries + 1] = handler(command)
    end
    root[event] = entries
  end
  write_json(path, data)
end

local CURSOR_EVENTS = { "beforeSubmitPrompt", "stop", "sessionStart", "sessionEnd" }

--- Cursor's native hooks.json uses flat handler arrays (schema version 1).
--- The statusLine channel is deliberately not used: its documented payload
--- (session/model/workspace/context-window metadata) carries no lifecycle
--- information, so it can never drive activity detection.
local function install_cursor(path, command)
  local data = read_json(path)
  data.version = type(data.version) == "number" and data.version or 1
  local root = type(data.hooks) == "table" and data.hooks or {}
  data.hooks = root
  for _, event in ipairs(CURSOR_EVENTS) do
    local entries = type(root[event]) == "table" and root[event] or {}
    local found = false
    for _, h in ipairs(entries) do
      if type(h) == "table" and type(h.command) == "string" and h.command:find("sidekick-event-bridge", 1, true) then
        h.command = command
        h.timeout = h.timeout or 5
        found = true
      end
    end
    if not found then
      entries[#entries + 1] = { command = command, timeout = 5 }
    end
    root[event] = entries
  end
  write_json(path, data)
end

--- Install the bundled Pi extension into Pi's global extension directory so a
--- hand-started `pi` reports lifecycle events too.
---
--- Sidekick-launched sessions no longer pass `--extension` once this copy is
--- identical (see `M.installed_globally`): Pi would load both and duplicate
--- every sideband event.
---@param home string
local function install_pi_extension(home)
  local source = vim.api.nvim_get_runtime_file("sk/extensions/pi-sidekick.ts", false)[1]
  if not source then
    error("missing sk/extensions/pi-sidekick.ts")
  end
  local dir = home .. "/.pi/agent/extensions"
  vim.fn.mkdir(dir, "p")
  install_script(source, dir, "pi-sidekick.ts")
end

--- Whether the bundled extension a tool ships is byte-identical to a globally
--- installed copy, meaning the CLI loads it on its own and sidekick must not
--- pass `--extension` a second time.
---@param name string name of the extension file under `sk/extensions`
---@param dir? string global extension directory for the tool
---@return boolean
function M.installed_globally(name, dir)
  local bundled = vim.api.nvim_get_runtime_file("sk/extensions/" .. name, false)[1]
  if not bundled then
    return false
  end
  local target = vim.fs.joinpath(dir or vim.fs.joinpath(vim.env.HOME or "", ".pi", "agent", "extensions"), name)
  if not vim.uv.fs_stat(target) then
    return false
  end
  local a, b = io.open(bundled, "r"), io.open(target, "r")
  if not a or not b then
    if a then
      a:close()
    end
    if b then
      b:close()
    end
    return false
  end
  local left, right = a:read("*a"), b:read("*a")
  a:close()
  b:close()
  return left == right
end

---@param opts? {home?:string,bridge?:string}
---@return table<string, boolean|string>
function M.install(opts)
  opts = opts or {}
  local home = opts.home or vim.env.HOME
  local bridge = opts.bridge or bridge_path()
  if type(home) ~= "string" or home == "" or not bridge or bridge == "" then
    return { error = "missing home or sidekick-event-bridge" }
  end
  local results = {}
  local bindir = state_bin(home)
  install_script(bridge, bindir, "sidekick-event-bridge")
  local stable_bridge = '"${XDG_STATE_HOME:-$HOME/.local/state}/nvim/sidekick/bin/sidekick-event-bridge"'
  local function command(tool)
    return stable_bridge .. " " .. tool
  end
  local function run(name, fn)
    local ok, err = pcall(fn)
    results[name] = ok and true or tostring(err)
  end
  run("claude", function()
    install_claude_format(home .. "/.claude/settings.json", command("claude"), "hooks")
  end)
  run("codex", function()
    install_claude_format(home .. "/.codex/hooks.json", command("codex"), "hooks")
  end)
  run("grok", function()
    install_claude_format(home .. "/.grok/hooks/sidekick.json", command("grok"), "hooks")
  end)
  run("devin", function()
    install_claude_format(home .. "/.config/devin/config.json", command("devin"), "hooks")
  end)
  run("agy", function()
    install_agy(home .. "/.gemini/config/hooks.json", command("agy"))
  end)
  run("cursor", function()
    install_cursor(home .. "/.cursor/hooks.json", command("cursor"))
  end)
  run("pi", function()
    install_pi_extension(home)
  end)
  return results
end

function M.setup()
  if vim.env.SIDEKICK_NATIVE_HOOKS == "0" then
    return
  end
  local ok, err = pcall(M.install)
  if not ok then
    require("sidekick.util").debug("Failed to install native agent hooks", err)
  end
end

return M
