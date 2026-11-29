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

---@alias sidekick.cli.ActivityStatus "idle"|"starting"|"working"|"waiting"|"done"|"error"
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
---@param event sidekick.cli.ActivityEvent
---@return sidekick.cli.ActivityStatus?
local function adapter(terminal, event)
  -- Native hook events (bridge-written) are authoritative; footer text
  -- markers only fill in when no native channel exists for the session.
  local conversation = terminal.conversation or (terminal.parent and terminal.parent.conversation)
  if conversation and terminal.tool then
    local ok_native, native = pcall(require("sidekick.cli.native_events").status, terminal.tool.name, conversation.id)
    if ok_native and native then
      return native
    end
  end
  local status = terminal.tool and terminal.tool.config and terminal.tool.config.status
  if type(status) ~= "function" then
    return
  end
  local ok, ret = pcall(status, terminal.tool, event)
  if ok then
    return ret
  end
  Util.debug("CLI status adapter failed", ret)
end

---@param terminal sidekick.cli.Terminal
---@param close? boolean
local function stop_timer(terminal, close)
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
  local exact = adapter(terminal, ev)
  if exact then
    M.set(terminal, exact)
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
  stop_timer(terminal)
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
  -- sidekick. A `done` verdict is only meaningful once a turn was observed,
  -- though: boot screens render the same idle footer.
  local exact = adapter(terminal, {
    type = "output",
    data = output,
    terminal = terminal,
  } --[[@as sidekick.cli.ActivityEvent]])
  if
    exact == "done"
    and not (terminal._sidekick_working or terminal.status == "working" or terminal.status == "waiting")
  then
    exact = nil
  end
  if exact then
    mark_unread(terminal)
    M.set(terminal, exact)
    return
  end
  if not terminal._sidekick_working then
    return
  end
  mark_unread(terminal)
  M.set(terminal, "working")
  complete_later(terminal)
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

return M
