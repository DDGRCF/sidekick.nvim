local Config = require("sidekick.config")
local Util = require("sidekick.util")

---@class sidekick.cli.muxer.Zellij: sidekick.cli.Session
---@field zellij_pane_id string
---@field zellij string
local M = {}
M.__index = M
M.priority = 50
M.external = false

M.tpl = [[
layout {
    pane command="{cmd}" {
      borderless true
      focus true
      name "{name}"
      close_on_exit true
      {args}
   }
}
session_serialization false
]]

function M:init()
  -- Sessions sidekick creates are named after the sid (see `terminal()`), so
  -- record it up front: every `zellij -s` command needs the name before any
  -- discovery pass could fill it in.
  self.mux_session = self.mux_session or self.sid
end

---@return sidekick.cli.terminal.Cmd?
---@param create boolean
function M:terminal(create)
  local layout = M.tpl
  layout = layout:gsub("{cmd}", self.tool.cmd[1])
  layout = layout:gsub("{name}", self.tool.name)
  if #self.tool.cmd == 1 then
    layout = layout:gsub("{args}", "")
  else
    local args = vim.list_slice(self.tool.cmd, 2)
    layout = layout:gsub("{args}", "args " .. table.concat(
      vim.tbl_map(function(a)
        return ("%q"):format(a)
      end, args),
      " "
    )) --[[@as string]]
  end

  local session = self.started and self.mux_session or self.sid

  local layout_file = Config.state("zellij-layout-" .. session .. ".kdl")
  vim.fn.writefile(vim.split(layout, "\n"), layout_file)
  Util.set_state(session, {
    tool = self.tool.name,
    cwd = self.cwd,
    instance_id = self.instance_id,
    title = self.title,
    conversation = self.conversation,
  })

  local cmd = { "zellij", "--layout", layout_file, "attach" }
  if create then
    cmd[#cmd + 1] = "--create"
  end
  cmd[#cmd + 1] = session
  return {
    cmd = cmd,
    env = {
      ZELLIJ = false,
      ZELLIJ_SESSION_NAME = false,
      ZELLIJ_PANE_ID = false,
    },
  }
end

---@return sidekick.cli.terminal.Cmd?
function M:start()
  if vim.env.ZELLIJ and Config.cli.mux.create ~= "terminal" then
    Util.warn({
      ("Zellij does not support `opts.cli.mux.create = %q`."):format(Config.cli.mux.create),
      ("Falling back to `%q`."):format("terminal"),
      "Please update your config.",
    })
  end
  -- Zellij's scripting API is too limited, so
  -- always run embedded sessions
  return self:terminal(true)
end

---@return sidekick.cli.terminal.Cmd?
function M:attach()
  -- Zellij's scripting API is too limited, so
  -- always run embedded sessions
  return self:terminal(false)
end

--- Inject synthetic mouse-wheel events into the pane. Agents that scroll
--- natively almost universally speak the SGR mouse protocol, and zellij
--- forwards the bytes to the application untouched.
---@param direction "up"|"down"
---@param count? integer wheel notches to send
function M:scroll_input(direction, count)
  -- SGR mouse wheel: ESC[<64;x;yM up, ESC[<65;x;yM down (x/y are ignored for wheels)
  local seq = (direction == "up" and "\x1b[<64;10;5M" or "\x1b[<65;10;5M"):rep(count or 1)
  local bytes = {}
  for i = 1, #seq do
    bytes[#bytes + 1] = tostring(seq:byte(i))
  end
  return Util.exec(vim.list_extend({ "zellij", "-s", self.mux_session, "action", "write" }, bytes), { notify = false })
    ~= nil
end

--- Scroll the pane through zellij's own scroll layer. Works uniformly for
--- every agent regardless of how it renders, and the user never leaves
--- terminal mode: the attach client repaints the scrolled viewport live.
---@param direction "up"|"down"
function M:scroll(direction)
  local action = direction == "up" and "half-page-scroll-up" or "half-page-scroll-down"
  return Util.exec({ "zellij", "-s", self.mux_session, "action", action }, { notify = false }) ~= nil
end

--- Kill the backing zellij session. `-f` kills a running session instead of
--- erroring out, which is exactly what "kill for good" means here.
---@return boolean killed
function M:kill()
  if not self.mux_session then
    return false
  end
  -- Report the real outcome: a missing or already-dead session makes the
  -- muxer exit non-zero, and telling the user it was killed would be a lie.
  return Util.exec({ "zellij", "delete-session", "-f", self.mux_session }, { notify = false }) ~= nil
end

function M.sessions()
  local sessions = Util.exec({ "zellij", "list-sessions", "-ns" }, { notify = false }) or {}
  local ret = {} ---@type sidekick.cli.session.State[]
  local Procs = require("sidekick.cli.procs")
  local procs ---@type sidekick.cli.Procs?
  local pid_cache = {}

  local function processes()
    procs = procs or Procs.new()
    return procs
  end

  local function find_pids(state, session_name)
    local cwd = require("sidekick.cli.session").cwd({ cwd = state.cwd })
    local key = table.concat({ state.tool, cwd, session_name }, "\31")
    if not pid_cache[key] then
      local tool = Config.tools()[state.tool]
      pid_cache[key] = {}
      if tool then
        -- Narrow the process list before touching /proc: `ps` reports every
        -- process on the machine, but readlink("/proc/<pid>/cwd") and
        -- read("/proc/<pid>/environ") are the expensive part.
        local candidates
        if type(tool.config.is_proc) == "string" then
          local name = tool.config.is_proc:gsub("\\", ""):gsub("^<", ""):gsub(">$", "")
          local pids = Procs.named(name)
          if pids and #pids > 0 then
            candidates = {}
            for _, pid in ipairs(pids) do
              local proc = processes():get(pid)
              if proc then
                candidates[#candidates + 1] = proc
              end
            end
          end
        end
        for _, proc in ipairs(candidates or processes():list()) do
          -- Cheap string match first: `proc.env` and `proc.cwd` read
          -- /proc/<pid>/{environ,cwd}, so they must only be resolved for
          -- processes that actually look like this tool. Resolving them for
          -- every process in the table blocked the editor for over a second.
          if tool:is_proc(proc) then
            local env = proc.env or {}
            -- ZELLIJ_SESSION_NAME is the authoritative owner of a process; it
            -- is set by the zellij server and cannot go stale the way a pane's
            -- recorded cwd can after the user cd's elsewhere.
            if env.ZELLIJ_SESSION_NAME == session_name then
              local proc_cwd = proc.cwd
              if not proc_cwd or require("sidekick.cli.session").cwd({ cwd = proc_cwd }) == cwd then
                pid_cache[key][#pid_cache[key] + 1] = proc.pid
              end
            end
          end
        end
      end
    end
    return pid_cache[key]
  end

  for _, s in ipairs(sessions) do
    local state = Util.get_state(s)
    if state then
      local pids = find_pids(state, s)
      -- A surviving Zellij session is not sufficient: the agent pane may
      -- already have exited while another pane keeps the session alive.
      if #pids > 0 then
        ret[#ret + 1] = {
          id = "zellij: " .. s,
          cwd = state.cwd,
          tool = state.tool,
          mux_session = s,
          pids = pids,
          instance_id = state.instance_id,
          title = state.title,
          conversation = state.conversation,
        }
      end
    end
  end

  return ret
end

---@param cb fun(output?:string)
function M:dump_async(cb)
  if not self.mux_session then
    return vim.schedule(cb)
  end
  vim.system(
    { "zellij", "-s", self.mux_session, "action", "dump-screen", "--full", "--ansi" },
    { text = true },
    function(result)
      vim.schedule(function()
        if result.code ~= 0 or not result.stdout or result.stdout == "" then
          return cb()
        end
        local lines = vim.split(result.stdout:gsub("\n$", ""), "\n")
        local max = Config.cli.mux.dump or 2000
        if #lines > max then
          lines = vim.list_slice(lines, #lines - max + 1)
        end
        cb(table.concat(lines, "\n"))
      end)
    end
  )
end

--- Dump the pane scrollback. Modern zellij (0.41+) preserves ANSI styling
--- and dumps the full scrollback straight to stdout, which is on par with
--- tmux capture-pane; older versions fall back to a plain-text dump.
---@return string?
function M:dump()
  local attempts = {
    { "zellij", "-s", self.mux_session, "action", "dump-screen", "--full", "--ansi" },
    { "zellij", "-s", self.mux_session, "action", "dump-screen" },
  }
  for _, cmd in ipairs(attempts) do
    local lines, ret = Util.exec(cmd, { notify = false })
    if ret and #lines > 0 then
      local max = Config.cli.mux.dump or 2000
      if #lines > max then
        lines = vim.list_slice(lines, #lines - max + 1)
        ret = table.concat(lines, "\n")
      end
      return ret
    end
  end
end

return M
