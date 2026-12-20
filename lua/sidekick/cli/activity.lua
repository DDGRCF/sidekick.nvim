local Config = require("sidekick.config")
local Util = require("sidekick.util")

local M = {}

local ACTIVITY_EVENT_INTERVAL = 100 -- ms

-- A submitted prompt is echoed back by the PTY. That echo is not evidence
-- that the agent started working, so it is ignored for this window.
local ECHO_WINDOW_MS = 3000

---@param str string
---@return string
local function normalize(str)
  return vim.trim(str:gsub("[%c]+", " "):gsub("%s+", " "))
end

---@param terminal sidekick.cli.Terminal
---@param output? string
---@return boolean
local function is_echo(terminal, output)
  local submit = terminal._sidekick_submit
  if not submit or type(output) ~= "string" or submit.text == "" then
    return false
  end
  if vim.uv.now() - submit.at > ECHO_WINDOW_MS then
    return false
  end
  -- The echo only contains the submitted prompt plus prompt decorations.
  return output:find(submit.text, 1, true) ~= nil and #output <= #submit.text + 32
end

---@alias sidekick.cli.ActivityStatus "idle"|"starting"|"working"|"waiting"|"done"|"error"|"detached"
---@alias sidekick.cli.ActivityEventType "input"|"output"|"ready"|"exit"

local function is_focused(terminal)
  if type(terminal.is_focused) ~= "function" then
    return false
  end
  local ok, focused = pcall(terminal.is_focused, terminal)
  return ok and focused == true
end

---@param terminal sidekick.cli.Terminal
---@param status sidekick.cli.ActivityStatus
---@param data? table
local function notify_status(terminal, status, data)
  local notifications = Config.cli.status.notify
  if type(notifications) ~= "table" or notifications[status] ~= true or terminal.closed or is_focused(terminal) then
    return
  end

  local tool = terminal.tool and terminal.tool.name or "agent"
  local icon = require("sidekick.cli.icons").tool(tool)
  local identity = icon and (icon .. " " .. tool) or tool
  local title = type(terminal.title) == "string" and vim.trim(terminal.title:gsub("[%c\r\n]+", " "):gsub("%s+", " "))
    or ""
  if title ~= "" and title ~= tool then
    identity = identity .. " · " .. title
  end

  local message
  if status == "waiting" then
    message = "Waiting for input"
  elseif status == "done" then
    message = "Finished"
  elseif status == "error" then
    message = data and type(data.code) == "number" and ("Exited with code %d"):format(data.code) or "Failed"
  else
    return
  end
  Util.notify(identity .. "\n" .. message, status == "error" and vim.log.levels.ERROR or vim.log.levels.INFO, {
    when = function()
      local current = Config.cli.status.notify
      return type(current) == "table"
        and current[status] == true
        and terminal.status == status
        and not terminal.closed
        and not is_focused(terminal)
    end,
  })
end

local function set_unread(terminal, unread)
  unread = unread == true
  if terminal._sidekick_unread == unread then
    return
  end
  terminal._sidekick_unread = unread
  Util.emit("SidekickCliAttention", {
    id = terminal.id,
    unread = unread,
  })
  local ok, Panel = pcall(require, "sidekick.cli.panel")
  if ok then
    Panel.refresh(terminal.id)
  end
end

local function mark_unread(terminal)
  if not is_focused(terminal) then
    set_unread(terminal, true)
  end
end

local stop_timer ---@type fun(terminal: sidekick.cli.Terminal, close?: boolean)

---@param terminal sidekick.cli.Terminal
---@param status sidekick.cli.ActivityStatus
---@param data? table
function M.set(terminal, status, data)
  terminal.last_activity = vim.uv.now()
  if terminal.status == status then
    local last = terminal._sidekick_activity_emitted_at
    if last and terminal.last_activity - last < ACTIVITY_EVENT_INTERVAL then
      return
    end
    terminal._sidekick_activity_emitted_at = terminal.last_activity
    Util.emit("SidekickCliActivity", {
      id = terminal.id,
      last_activity = terminal.last_activity,
    })
    return
  end
  terminal.status = status
  terminal._sidekick_activity_emitted_at = terminal.last_activity
  -- A finished turn ends the working phase, so unrelated repaints (a TUI
  -- redrawing its clock, token counter or status line) can no longer flip the
  -- agent back to `working` through the generic output path.
  if status == "waiting" or status == "done" or status == "error" or status == "idle" then
    terminal._sidekick_working = false
    stop_timer(terminal)
  end
  if status == "waiting" or status == "done" or status == "error" then
    mark_unread(terminal)
  end
  notify_status(terminal, status, data)
  Util.emit(
    "SidekickCliStatus",
    vim.tbl_extend("force", {
      id = terminal.id,
      status = status,
    }, data or {})
  )
  local ok, Panel = pcall(require, "sidekick.cli.panel")
  if ok then
    Panel.refresh(terminal.id)
  end
end

---@param terminal sidekick.cli.Terminal
---@param tool string
---@param conversation sidekick.cli.Conversation?
local function register_sideband(terminal, tool, conversation)
  if (tool ~= "pi" and tool ~= "omp") or type(conversation) ~= "table" then
    return
  end
  local env_name = tool == "pi" and "SIDEKICK_PI_SESSION_FILE" or "SIDEKICK_OMP_SESSION_FILE"
  local control = conversation.data and conversation.data.control
  local function env_value(source)
    return source and source.tool and source.tool.env and source.tool.env[env_name] or nil
  end
  control = control or env_value(terminal) or env_value(terminal.parent)
  if type(control) ~= "string" or control == "" then
    return
  end
  local path = control:gsub("%.json$", "") .. ".events.jsonl"
  local Native = require("sidekick.cli.native_events")
  local key = type(conversation.id) == "string" and Native.key(tool, conversation.id) or nil
  if key then
    Native.watch_file(tool, key, path)
  end
end

---@param terminal sidekick.cli.Terminal
---@return string[]
local function native_keys(terminal)
  local tool = terminal.tool and terminal.tool.name
  if type(tool) ~= "string" or tool == "" then
    return {}
  end
  local Native = require("sidekick.cli.native_events")
  local ret = {} ---@type string[]
  local seen = {} ---@type table<string, boolean>
  local function add(conversation)
    register_sideband(terminal, tool, conversation)
    local id = type(conversation) == "table" and conversation.id or nil
    local key = type(id) == "string" and Native.key(tool, id) or nil
    if key and not seen[key] then
      seen[key] = true
      ret[#ret + 1] = key
    end
  end
  -- For mux-backed terminals the parent is the logical provider session and
  -- receives asynchronously refreshed conversation metadata first.
  add(terminal.parent and terminal.parent.conversation)
  add(terminal.conversation)
  return ret
end

---@param terminal sidekick.cli.Terminal
---@param key string
---@param state sidekick.cli.NativeEventState
---@return boolean
local function native_ignored(terminal, key, state)
  return terminal._sidekick_native_ignore_key == key
    and type(terminal._sidekick_native_ignore_seq) == "number"
    and state.seq <= terminal._sidekick_native_ignore_seq
end

--- Read the current native state for a terminal. The second result is the
--- state even when it was invalidated by a newer local input; the fourth
--- result means a native channel exists for the current conversation.
---@param terminal sidekick.cli.Terminal
---@return sidekick.cli.ActivityStatus? status
---@return sidekick.cli.NativeEventState? state
---@return string? key
---@return boolean present
local function native_lookup(terminal)
  local keys = native_keys(terminal)
  if #keys == 0 then
    return
  end
  local Native = require("sidekick.cli.native_events")
  for _, key in ipairs(keys) do
    local ok, status, state = pcall(Native.status_key, key)
    if ok and type(state) == "table" then
      if native_ignored(terminal, key, state) then
        return nil, state, key, true
      end
      return status, state, key, true
    end
  end
  return nil, nil, keys[1], false
end

---@param terminal sidekick.cli.Terminal
---@param event sidekick.cli.ActivityEvent
---@return sidekick.cli.ActivityStatus? status
---@return "native"|"markers"|nil source
---@return sidekick.cli.NativeEventState? native_state
local function adapter(terminal, event)
  -- Native hook events (bridge-written) are authoritative; footer text
  -- markers only fill in when no native channel exists for the session.
  -- Process exit is terminal-local evidence, though, so a sticky native
  -- lifecycle state must never mask a non-zero exit.
  if event.type ~= "exit" then
    local native, native_state, _, native_present = native_lookup(terminal)
    if native_present then
      return native, "native", native_state
    end
  end
  local status = terminal.tool and terminal.tool.config and terminal.tool.config.status
  if type(status) ~= "function" then
    return
  end
  local ok, ret = pcall(status, terminal.tool, event)
  if ok then
    return ret, ret and "markers" or nil
  end
  Util.debug("CLI status adapter failed", ret)
end

---@param terminal sidekick.cli.Terminal
---@param close? boolean
function stop_timer(terminal, close)
  terminal._sidekick_activity_generation = (terminal._sidekick_activity_generation or 0) + 1
  local timer = terminal.activity_timer
  if timer and not timer:is_closing() then
    timer:stop()
    if close then
      timer:close()
    end
  end
  if close then
    terminal.activity_timer = nil
  end
end

---@param terminal sidekick.cli.Terminal
local function complete_later(terminal)
  stop_timer(terminal)
  local generation = terminal._sidekick_activity_generation
  local timer = terminal.activity_timer or vim.uv.new_timer()
  if not timer then
    return
  end
  terminal.activity_timer = timer
  timer:start(math.max(0, Config.cli.status.quiet_ms), 0, function()
    timer:stop()
    vim.schedule(function()
      if
        terminal._sidekick_activity_generation == generation
        and terminal:is_running()
        and terminal.status == "working"
      then
        M.set(terminal, "done")
      end
    end)
  end)
end

-- A status alone can come from startup hooks or a repaint. Only a submitted
-- prompt or an explicit turn boundary is evidence for automatic restore.
local turn_events = {
  UserPromptSubmit = true,
  beforeSubmitPrompt = true,
  agent_start = true,
}

local function mark_turn(terminal)
  terminal._sidekick_has_turn = true
  if terminal.parent then
    terminal.parent._sidekick_has_turn = true
  end
end

--- Apply an authoritative native lifecycle event. Native states do not use
--- the quiet-output completion heuristic: the hook stream itself carries the
--- next turn boundary.
---@param terminal sidekick.cli.Terminal
---@param status sidekick.cli.ActivityStatus
---@param data? sidekick.cli.NativeEventState|table
function M.native(terminal, status, data)
  if type(status) ~= "string" then
    return
  end
  if type(data) == "table" and turn_events[data.event] then
    mark_turn(terminal)
  end
  if status == "working" or status == "waiting" or status == "done" then
    terminal._sidekick_working = true
  elseif status == "idle" then
    terminal._sidekick_working = false
  end
  if type(data) == "table" then
    terminal._sidekick_native_key = data.key or terminal._sidekick_native_key
    terminal._sidekick_native_seq = data.seq or terminal._sidekick_native_seq
  end
  stop_timer(terminal)
  M.set(terminal, status, data)
end

---@class sidekick.cli.ActivityEvent
---@field type sidekick.cli.ActivityEventType
---@field data? string
---@field code? integer
---@field terminal sidekick.cli.Terminal

---@param terminal sidekick.cli.Terminal
---@param kind sidekick.cli.ActivityEventType
---@param opts? {data?:string,code?:integer}
local function event(terminal, kind, opts)
  opts = opts or {}
  local ev = {
    type = kind,
    data = opts.data,
    code = opts.code,
    terminal = terminal,
  } --[[@as sidekick.cli.ActivityEvent]]
  local exact, source, native_state = adapter(terminal, ev)
  if exact then
    if source == "native" then
      M.native(terminal, exact, native_state)
    else
      M.set(terminal, exact)
    end
    return exact
  end
end

---@param terminal sidekick.cli.Terminal
function M.starting(terminal)
  stop_timer(terminal)
  M.set(terminal, "starting")
end

---@param terminal sidekick.cli.Terminal
function M.ready(terminal)
  if not event(terminal, "ready") and terminal.status == "starting" then
    M.set(terminal, "idle")
  end
end

---@param terminal sidekick.cli.Terminal
---@param input? string
function M.input(terminal, input)
  if terminal._sidekick_pending_text or (type(input) == "string" and input:find("%S")) then
    mark_turn(terminal)
  end
  terminal._sidekick_pending_text = nil
  stop_timer(terminal)
  -- The previous native lifecycle state is stale the moment the user submits
  -- input. Remember its sequence so a prior `Stop` cannot win the race
  -- against the not-yet-written `UserPromptSubmit` hook for this turn.
  local _, native_state, native_key = native_lookup(terminal)
  if native_state and native_key then
    terminal._sidekick_native_ignore_key = native_key
    terminal._sidekick_native_ignore_seq = native_state.seq
  end
  if type(input) == "string" then
    local text = normalize(input)
    if text ~= "" then
      terminal._sidekick_submit = { text = text, at = vim.uv.now() }
    end
  end
  terminal._sidekick_working = true
  if not event(terminal, "input", { data = input }) then
    M.set(terminal, "working")
  end
end

---@param terminal sidekick.cli.Terminal
---@param output? string
function M.output(terminal, output)
  if is_echo(terminal, output) then
    return
  end
  -- Exact footer markers describe the screen, so they apply even when the
  -- prompt was typed straight into the terminal instead of sent through
  -- sidekick. A marker-derived `done` verdict is only meaningful once a turn
  -- was observed, though: boot screens render the same idle footer.
  local exact, source, native_state = adapter(terminal, {
    type = "output",
    data = output,
    terminal = terminal,
  } --[[@as sidekick.cli.ActivityEvent]])
  if
    exact == "done"
    and source ~= "native"
    and not (terminal._sidekick_working or terminal.status == "working" or terminal.status == "waiting")
  then
    exact = nil
  end
  if exact then
    mark_unread(terminal)
    if source == "native" then
      M.native(terminal, exact, native_state)
    else
      M.set(terminal, exact)
    end
    return
  end
  if not terminal._sidekick_working then
    return
  end
  mark_unread(terminal)
  M.set(terminal, "working")
  if source ~= "native" then
    complete_later(terminal)
  end
end

---@param terminal sidekick.cli.Terminal
function M.ack(terminal)
  M.read(terminal)
  if terminal.status == "done" then
    terminal._sidekick_working = false
    stop_timer(terminal)
    M.set(terminal, "idle")
  end
end

---@param terminal sidekick.cli.Terminal
function M.read(terminal)
  set_unread(terminal, false)
end

---@param terminal sidekick.cli.Terminal
---@return boolean focused
function M.focus(terminal)
  if not is_focused(terminal) then
    return false
  end
  M.read(terminal)
  return true
end

---@param terminal sidekick.cli.Terminal
---@param code integer
function M.exit(terminal, code)
  stop_timer(terminal)
  if not event(terminal, "exit", { code = code }) then
    M.set(terminal, code == 0 and "idle" or "error", { code = code })
  end
end

---@param terminal sidekick.cli.Terminal
function M.close(terminal)
  stop_timer(terminal, true)
end

---@param terminal sidekick.cli.Terminal
---@return boolean
function M.unread(terminal)
  return terminal._sidekick_unread == true
end

---@param terminal sidekick.cli.Terminal
---@param key string
---@return boolean
local function native_matches(terminal, key)
  for _, candidate in ipairs(native_keys(terminal)) do
    if candidate == key then
      return true
    end
  end
  return false
end

---@param ev {data?:any}
local function dispatch_native_event(ev)
  local data = ev.data
  if type(data) ~= "table" or type(data.key) ~= "string" or type(data.status) ~= "string" then
    return
  end
  local ok, Terminal = pcall(require, "sidekick.cli.terminal")
  if not ok or type(Terminal.terminals) ~= "table" then
    return
  end
  for _, terminal in pairs(Terminal.terminals) do
    if native_matches(terminal, data.key) then
      local ignored = data.seq
        and terminal._sidekick_native_ignore_key == data.key
        and type(terminal._sidekick_native_ignore_seq) == "number"
        and data.seq <= terminal._sidekick_native_ignore_seq
      if not ignored then
        M.native(terminal, data.status, data)
      end
    end
  end
end

vim.api.nvim_create_autocmd("User", {
  group = vim.api.nvim_create_augroup("sidekick.cli.activity.native", { clear = true }),
  pattern = "SidekickCliNativeEvent",
  callback = dispatch_native_event,
})

return M
