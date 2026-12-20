local Config = require("sidekick.config")
local Session = require("sidekick.cli.session")
local Util = require("sidekick.util")

local M = {}

local function call(fn, ...)
  local ok, ret, reason = pcall(fn, ...)
  if ok then
    return ret, reason
  end
  Util.debug("CLI resume adapter failed", ret)
end

--- Capture a session without blocking the editor.
--- Adapters that can talk to a provider API implement `capture_async`; every
--- other tool falls back to the synchronous capture.
---@param session sidekick.cli.Session
---@param cb? fun(conversation: sidekick.cli.Conversation?)
---@return boolean handled
function M.capture_async(session, cb)
  session = Session.logical(session)
  local adapter = session.tool and session.tool.config.resume
  if type(adapter) ~= "table" or vim.islist(adapter) or type(adapter.capture_async) ~= "function" then
    return false
  end
  local ok, err = pcall(adapter.capture_async, session.tool, session, function(conversation)
    if type(conversation) == "string" then
      conversation = { id = conversation }
    end
    if type(conversation) == "table" then
      conversation = require("sidekick.cli.session").set_conversation(session, conversation)
    end
    if cb then
      cb(conversation)
    end
  end)
  if not ok then
    Util.debug("CLI async resume capture failed", err)
    return false
  end
  return true
end

--- Capture using only local knowledge, never a network round-trip. Used by
--- workspace snapshots, which run on every agent state change.
---@param attached sidekick.cli.Session
---@return sidekick.cli.Conversation?
function M.capture_cached(attached)
  local session = Session.logical(attached)
  local adapter = session.tool and session.tool.config.resume
  if type(adapter) == "table" and not vim.islist(adapter) then
    if type(adapter.capture_cached) == "function" then
      local ok, conversation = pcall(adapter.capture_cached, session.tool, session)
      if ok and type(conversation) == "table" then
        return require("sidekick.cli.session").set_conversation(session, conversation)
      end
      return
    end
  end
  -- Discovery needs the wrapper buffer and pids as well as the mux parent.
  return M.capture(attached)
end

---@param session sidekick.cli.Session
---@param opts? {require_current?:boolean}
---@return sidekick.cli.Conversation?
function M.capture(session, opts)
  local attached = session
  session = Session.logical(attached)
  local adapter = session.tool.config.resume
  if type(adapter) == "table" and not vim.islist(adapter) and type(adapter.capture) == "function" then
    local capture_session = setmetatable({
      pids = {},
      buf = attached.buf or session.buf,
    }, { __index = session })
    vim.list_extend(capture_session.pids, session.pids or {})
    if attached ~= session then
      vim.list_extend(capture_session.pids, attached.pids or {})
    end
    if session.mux_session and (session.backend == "tmux" or session.backend == "zellij") then
      -- Reuse the cached discovery snapshot. Calling the backend's `sessions`
      -- directly re-scans every pane's process tree, and `capture` runs once
      -- per terminal during a workspace save -- that made a save with several
      -- agents block the editor for seconds.
      local ok, discovered = pcall(require("sidekick.cli.session").sessions)
      if ok then
        for _, candidate in ipairs(discovered or {}) do
          if
            candidate.mux_session == session.mux_session
            and (not candidate.instance_id or candidate.instance_id == session.instance_id)
          then
            vim.list_extend(capture_session.pids, candidate.pids or {})
          end
        end
      end
    end
    local conversation = call(adapter.capture, session.tool, capture_session)
    if type(conversation) == "string" then
      conversation = { id = conversation }
    end
    if type(conversation) == "table" then
      conversation = require("sidekick.cli.session").set_conversation(session, conversation)
      return vim.deepcopy(conversation)
    end
  end
  if opts and opts.require_current then
    -- Provider discovery is authoritative for external sessions. A managed
    -- session is the exception: its exact id was assigned to the command
    -- before it started, so the cached metadata remains authoritative while
    -- the provider creates its transcript file.
    local cached = session.conversation or attached.conversation
    if cached and cached.data and cached.data.managed == true then
      return vim.deepcopy(cached)
    end
    return
  end
  if session.conversation or attached.conversation then
    return vim.deepcopy(session.conversation or attached.conversation)
  end
end

---@param tool sidekick.cli.Tool
---@param saved sidekick.cli.WorkspaceAgent
---@return string[]? cmd
---@return "exact"|"unsupported" mode
function M.command(tool, saved)
  local conversation = saved.conversation
  if
    type(conversation) ~= "table"
    or conversation.provider ~= tool.name
    or conversation.resumable ~= true
    or type(conversation.id) ~= "string"
    or conversation.id == ""
    or conversation.id:sub(1, 1) == "-"
    or #conversation.id > 4096
    or conversation.id:find("[%c%s]")
  then
    return nil, "unsupported"
  end
  local function exact(cmd)
    if type(cmd) ~= "table" then
      return nil, "unsupported"
    end
    -- Every spawn path funnels through here, so the cross-process writer lock
    -- is enforced uniformly for nvim opens, workspace restores and the
    -- headless remote.lua launcher alike.
    return require("sidekick.cli.writer_lock").wrap(cmd, conversation.provider or tool.name, conversation.id), "exact"
  end
  local adapter = tool.config.resume
  if type(adapter) == "function" then
    return exact(call(adapter, tool, conversation, saved))
  end
  if type(adapter) == "table" and not vim.islist(adapter) then
    if type(adapter.command) == "function" then
      return exact(call(adapter.command, tool, conversation, saved))
    end
    adapter = adapter.args
  end

  local args = adapter
  if type(args) ~= "table" or #args == 0 then
    return nil, "unsupported"
  end

  local cmd = vim.deepcopy(tool.cmd)
  vim.list_extend(cmd, args)
  cmd[#cmd + 1] = conversation.id
  return exact(cmd)
end

---@param tool sidekick.cli.Tool
---@param terminal sidekick.cli.Terminal
---@param saved sidekick.cli.WorkspaceAgent
---@return boolean?,string?
function M.verify(tool, terminal, saved)
  return require("sidekick.cli.perf").timed(
    ("resume.verify %s %s"):format(
      tool and tool.name or "?",
      saved and saved.conversation and saved.conversation.id or "?"
    ),
    M.verify_impl,
    tool,
    terminal,
    saved
  )
end

---@param tool sidekick.cli.Tool
---@param terminal sidekick.cli.Terminal
---@param saved sidekick.cli.WorkspaceAgent
function M.verify_impl(tool, terminal, saved)
  local adapter = tool.config.resume
  if type(adapter) == "table" and not vim.islist(adapter) and type(adapter.verify) == "function" then
    return call(adapter.verify, tool, terminal, saved.conversation, saved)
  end
  return false
end

--- Whether this tool can answer verification without blocking the editor.
---@param tool sidekick.cli.Tool
function M.can_verify_async(tool)
  local adapter = tool.config.resume
  return type(adapter) == "table"
    and not vim.islist(adapter)
    and type(adapter.verify_step) == "function"
    and adapter.verify_step_async == true
end

--- Verify without blocking the editor for the whole timeout.
---
--- Resuming a native command is fast to start and slow to answer: the agent
--- only writes its transcript once it is up, which can take seconds. Waiting
--- synchronously would freeze every window meanwhile, so the answer arrives on
--- a timer instead and `cb` runs exactly once.
---
--- Falls back to the blocking `M.verify` for tools that cannot be polled.
---@param tool sidekick.cli.Tool
---@param terminal sidekick.cli.Terminal
---@param saved sidekick.cli.WorkspaceAgent
---@param cb fun(matched:boolean, reason:string?)
---@return boolean async
function M.verify_async(tool, terminal, saved, cb)
  local adapter = tool.config.resume
  if not M.can_verify_async(tool) or not saved.conversation then
    local matched, reason = M.verify(tool, terminal, saved)
    -- `nil` means "cannot confirm yet without blocking" (e.g. Devin's cold
    -- session cache); only explicit `false` rejects the resumed session.
    cb(matched ~= false, reason)
    return false
  end
  local timeout = math.max(1000, Config.cli.workspace.resume_timeout_ms)
  local ProviderSessions = require("sidekick.cli.provider_sessions")
  local started = vim.uv.now()
  local provider = adapter.provider
  ProviderSessions.verify_poll_async({
    provider = provider,
    terminal = terminal,
    conversation = saved.conversation,
    timeout = timeout,
    step = function()
      -- Method signature is `(self, terminal, conversation, started)`.
      return adapter.verify_step(adapter, terminal, saved.conversation, started)
    end,
    cb = function(matched, reason)
      if matched then
        require("sidekick.cli.session").set_conversation(Session.logical(terminal), saved.conversation)
      end
      cb(matched, reason)
    end,
  })
  return true
end

---@param tool sidekick.cli.Tool
---@param saved sidekick.cli.WorkspaceAgent
---@return boolean,string?
function M.preflight(tool, saved)
  -- The cross-process writer lock is provider-independent: any sidekick-spawned
  -- writer — in any nvim instance or mux pane — holds it for the agent's whole
  -- lifetime, so it is the strongest duplicate-resume signal available here.
  local status = require("sidekick.cli.writer_lock").conversation_status(saved.conversation, tool.name)
  if status == "active" then
    return false, "active_writer"
  elseif status == "unknown" then
    return false, "writer_unknown"
  end
  local adapter = tool.config.resume
  if type(adapter) == "table" and not vim.islist(adapter) and type(adapter.preflight) == "function" then
    local ok, reason = call(adapter.preflight, tool, saved.conversation, saved)
    return ok == true, reason
  end
  return false
end

---@param tool sidekick.cli.Tool
---@param saved sidekick.cli.WorkspaceAgent
function M.env(tool, saved)
  local adapter = tool.config.resume
  if type(adapter) == "table" and not vim.islist(adapter) and type(adapter.env) == "function" then
    local env = call(adapter.env, tool, saved.conversation, saved)
    return type(env) == "table" and env or nil
  end
end

return M
