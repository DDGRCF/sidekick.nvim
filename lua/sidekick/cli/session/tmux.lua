local Config = require("sidekick.config")
local Util = require("sidekick.util")

---@class sidekick.cli.muxer.Tmux: sidekick.cli.Session
---@field tmux_pane_id string
---@field tmux_pid number
local M = {}
M.__index = M

local PANE_FORMAT =
  "#{session_id}:#{pane_id}:#{pane_pid}:#{session_name}:#{?pane_current_path,#{pane_current_path},#{pane_start_path}}"

---@return sidekick.cli.terminal.Cmd?
function M:attach()
  -- Attach by the recorded session name, not only sidekick-named sessions: a
  -- session started outside this editor (or in a previous instance) still has
  -- a live process worth reattaching, and the explicit attach path is the
  -- user asking for exactly that.
  if self.mux_session then
    return { cmd = { "tmux", "attach-session", "-t", self.mux_session } }
  end
end

function M:is_session()
  local legacy = require("sidekick.cli.session").sid({ tool = self.tool.name, cwd = self.cwd })
  return self.mux_session == self.sid or self.mux_session == legacy
end

function M:init()
  if self.started then
    self.external = not self:is_session()
  else
    if self.external == nil then
      self.external = vim.env.TMUX and Config.cli.mux.create ~= "terminal"
    end
    self.mux_session = self.sid
  end
  self.priority = self.external and 10 or 50
end

---@return sidekick.cli.terminal.Cmd?
function M:start()
  if not self.external then
    local cmd = { "tmux", "new", "-A", "-s", self.id }
    vim.list_extend(cmd, { "-c", self.cwd })
    self:add_cmd(cmd)
    vim.list_extend(cmd, { ";", "set-option", "status", "off" })
    vim.list_extend(cmd, { ";", "set-option", "detach-on-destroy", "on" })
    return { cmd = cmd }
  elseif Config.cli.mux.create == "window" then
    local cmd = { "tmux", "new-window", "-dP", "-c", self.cwd, "-F", PANE_FORMAT }
    self:add_cmd(cmd)
    self:spawn(cmd)
    Util.info(("Started **%s** in a new tmux window"):format(self.tool.name))
  elseif Config.cli.mux.create == "split" then
    local cmd = { "tmux", "split-window", "-dP", "-c", self.cwd, "-F", PANE_FORMAT }
    cmd[#cmd + 1] = Config.cli.mux.split.vertical and "-h" or "-v"
    local size = Config.cli.mux.split.size
    vim.list_extend(cmd, { "-l", tostring(size <= 1 and ((size * 100) .. "%") or size) })
    self:add_cmd(cmd)
    self:spawn(cmd)
    Util.info(("Started **%s** in a new tmux split"):format(self.tool.name))
  end
end

--- Execute the given tmux command and update the session info,
--- based on the first pane returned.
---@param cmd string[]
function M:spawn(cmd)
  local pane = M.panes({ cmd = cmd, notify = true })[1]
  if pane then
    self.id = pane.skid
    self.tmux_pane_id = pane.id
    self.mux_session = pane.session_name
    self.tmux_pid = pane.pid
    self.started = true
    require("sidekick.cli.session").persist(self)
  end
end

function M:is_running()
  return self.tmux_pid and vim.api.nvim_get_proc(self.tmux_pid) ~= nil
end

--- Kill the backing tmux session. Unlike `close` on the nvim side, which only
--- detaches the client, this stops the agent process for good.
---@return boolean killed
function M:kill()
  if not self.mux_session then
    return false
  end
  -- Report the real outcome: a missing or already-dead session makes the
  -- muxer exit non-zero, and telling the user it was killed would be a lie.
  return Util.exec({ "tmux", "kill-session", "-t", self.mux_session }, { notify = false }) ~= nil
end

---@param ret string[]
function M:add_cmd(ret)
  for key, value in pairs(self.tool.env or {}) do
    if value == false then
      vim.list_extend(ret, { "-u", key }) -- unset
    else
      vim.list_extend(ret, { "-e", ("%s=%s"):format(key, tostring(value)) })
    end
  end
  vim.list_extend(ret, self.tool.cmd)
end

---@param opts? { cmd?:string[], notify?:boolean }
function M.panes(opts)
  opts = opts or {}
  -- List all panes in current session with their command and cwd
  local cmd = opts.cmd or { "tmux", "list-panes", "-a", "-F", PANE_FORMAT }
  local lines = Util.exec(cmd, { notify = opts.notify == true })
  local panes = {} ---@type sidekick.tmux.Pane[]
  for _, line in ipairs(lines or {}) do
    local session_id, id, pid, session_name, cwd = line:match("^(%$%d+):(%%%d+):(%d+):(.-):(.*)$")
    if id and pid and session_name and cwd then
      pid = assert(tonumber(pid), "invalid tmux pane_pid: " .. pid) --[[@as number]]
      ---@class sidekick.tmux.Pane
      panes[#panes + 1] = {
        skid = ("tmux %s"):format(pid), -- unique id for the pane
        pid = pid, -- process id of the pane
        id = id, -- tmux pane id
        session_name = session_name,
        session_id = session_id,
        cwd = cwd,
      }
    end
  end
  return panes
end

function M.clients()
  local lines = Util.exec({ "tmux", "list-clients", "-F", "#{session_id}:#{client_pid}" }, { notify = false })
  local ret = {} ---@type table<string, integer>[]
  for _, line in ipairs(lines or {}) do
    local session_id, pid = line:match("^(%$%d+):(%d+)$")
    if session_id and pid then
      pid = assert(tonumber(pid), "invalid tmux client_pid: " .. pid) --[[@as number]]
      ret[session_id] = ret[session_id] or {}
      table.insert(ret[session_id], pid)
    end
  end
  return ret
end

function M.sessions()
  local panes = M.panes()
  if #panes == 0 then
    return {}
  end
  local ret = {} ---@type sidekick.cli.session.State[]
  local tools = Config.tools()

  local clients = M.clients()

  local Procs = require("sidekick.cli.procs")
  local procs = Procs.new()
  for _, pane in ipairs(panes) do
    procs:walk(pane.pid, function(proc)
      for _, tool in pairs(tools) do
        if tool:is_proc(proc) then
          local meta = Util.get_state(pane.skid) or Util.get_state(pane.session_name) or {}
          local session_cwd = proc.cwd or pane.cwd
          local legacy = require("sidekick.cli.session").sid({ tool = tool.name, cwd = session_cwd })
          local suffix = pane.session_name:match("^" .. vim.pesc(legacy) .. " ([0-9a-fA-F]+)$")
          suffix = suffix and #suffix == 8 and suffix or nil
          local pids = Procs.pids(pane.pid)
          vim.list_extend(pids, clients[pane.session_id] or {})
          ret[#ret + 1] = {
            id = pane.skid,
            cwd = session_cwd,
            tool = tool,
            tmux_pane_id = pane.id,
            tmux_pid = pane.pid,
            mux_session = pane.session_name,
            pids = pids,
            instance_id = meta.instance_id or suffix,
            title = meta.title,
            conversation = meta.conversation,
          }
          return true
        end
      end
    end)
  end

  return ret
end

function M:pane_id()
  if self.tmux_pane_id then
    return self.tmux_pane_id
  end
  if not self.external then
    self:spawn({ "tmux", "list-panes", "-s", "-F", PANE_FORMAT, "-t", self.mux_session })
  end
  return self.tmux_pane_id
end

--- Inject synthetic mouse-wheel events into the pane (SGR mouse protocol).
---@param direction "up"|"down"
---@param count? integer wheel notches to send
function M:scroll_input(direction, count)
  local pane = self:pane_id()
  if not pane then
    return false
  end
  local seq = (direction == "up" and "\x1b[<64;10;5M" or "\x1b[<65;10;5M"):rep(count or 1)
  local hex = {}
  for i = 1, #seq do
    hex[#hex + 1] = ("%02x"):format(seq:byte(i))
  end
  return Util.exec(vim.list_extend({ "tmux", "send-keys", "-t", pane, "-H" }, hex), { notify = false }) ~= nil
end

--- Scroll the pane through tmux copy mode. `send-keys -X` fails with "not in
--- a mode" outside copy mode, so enter it first (a no-op when already there);
--- `-e` leaves copy mode again once scrolled back to the bottom.
---@param direction "up"|"down"
function M:scroll(direction)
  local pane = self:pane_id()
  if not pane then
    return false
  end
  local cmd = direction == "up" and "halfpage-up" or "halfpage-down"
  return Util.exec(
    { "tmux", "copy-mode", "-e", "-t", pane, ";", "send-keys", "-t", pane, "-X", cmd },
    { notify = false }
  ) ~= nil
end

---Send text to a tmux pane
function M:send(text)
  local function send()
    local buffer = "sidekick-" .. self.tmux_pane_id
    Util.exec({ "tmux", "load-buffer", "-b", buffer, "-" }, { stdin = text })
    Util.exec({ "tmux", "paste-buffer", "-b", buffer, "-d", "-r", "-t", self.tmux_pane_id })
  end

  if self.tool.mux_focus then
    -- Send focus-in first for TUI apps that ignore input while unfocused.
    Util.exec({ "tmux", "send-keys", "-t", self.tmux_pane_id, "Escape", "[", "I" })
    vim.defer_fn(send, 50) -- slight delay to ensure focus event is processed first
  else
    send()
  end
end

---Send text to a tmux pane
function M:submit()
  Util.exec({ "tmux", "send-keys", "-t", self.tmux_pane_id, "Enter" })
end

function M:dump()
  local pane_id = self:pane_id()
  if not pane_id then
    return
  end
  local _, ret =
    Util.exec({ "tmux", "capture-pane", "-p", "-t", pane_id, "-S", "-" .. Config.cli.mux.dump, "-E", "-", "-e" })
  return ret
end

---@param cb fun(output?:string)
function M:dump_async(cb)
  local function run(cmd, done)
    local completed, exited = false, false
    local timer = assert(vim.uv.new_timer())
    local job
    local function finish(output)
      if completed then
        return
      end
      completed = true
      if not timer:is_closing() then
        timer:stop()
        timer:close()
      end
      done(output)
    end
    job = vim.system(cmd, { text = true }, function(result)
      exited = true
      vim.schedule(function()
        finish(result.code == 0 and result.stdout or nil)
      end)
    end)
    timer:start(
      2000,
      0,
      vim.schedule_wrap(function()
        finish()
        if not exited then
          job:kill(15)
          vim.defer_fn(function()
            if not exited then
              job:kill(9)
            end
          end, 250)
        end
      end)
    )
  end
  local function capture(pane_id)
    run({ "tmux", "capture-pane", "-p", "-t", pane_id, "-S", "-" .. Config.cli.mux.dump, "-E", "-", "-e" }, cb)
  end
  if self.tmux_pane_id then
    return capture(self.tmux_pane_id)
  end
  if not self.mux_session then
    return vim.schedule(cb)
  end
  run({ "tmux", "list-panes", "-s", "-F", PANE_FORMAT, "-t", self.mux_session }, function(output)
    local pane_id = output and output:match("^%$%d+:(%%%d+):") or nil
    if not pane_id then
      return cb()
    end
    self.tmux_pane_id = pane_id
    capture(pane_id)
  end)
end

return M
