local Config = require("sidekick.config")
local Resume = require("sidekick.cli.resume")
local Session = require("sidekick.cli.session")
local Util = require("sidekick.util")

local M = {
  did_setup = false,
  restoring = false,
  partial = false,
  restore_pending = false,
  restore_waiters = {},
  --- Agents this editor session could not restore. They are merged back into
  --- every save so a transient failure (provider writer conflict, a cwd that is
  --- momentarily unmounted) never deletes the only record of them.
  retain = {},
}

local state_key = "cli-workspace"
local version = 1

---@class sidekick.cli.WorkspaceAgent
---@field key string
---@field tool string
---@field cwd string
---@field backend string
---@field mux_session? string
---@field instance_id string
---@field title? string
---@field conversation? sidekick.cli.Conversation
---@field forked_from? sidekick.cli.ForkInfo
---@field status? sidekick.cli.ActivityStatus
---@field has_turn? boolean
---@field restore_blocked? boolean defer automatic retries while a provider writer conflict remains
---@field blocked_count? integer consecutive restores that reported this agent blocked
---@field panel_id? string panel (`tab.id`) this agent was last restored into

---@class sidekick.cli.WorkspaceState
---@field version integer
---@field saved_at integer
---@field last_exit? table<string,table<string,string>>
---@field agents sidekick.cli.WorkspaceAgent[]
---@field panels sidekick.cli.WorkspacePanel[]

local function terminal_key(t)
  return require("sidekick.cli.panel").workspace_key(t)
end

---@param reason? string
---@return boolean
local function resume_blocked(reason)
  return reason == "active_writer" or reason == "writer_unknown"
end

---@param tool string
---@param reason? string
---@return string
local function blocked_message(tool, reason)
  if reason == "active_writer" then
    return ("CLI tool `%s` already has an active conversation writer; skipping resume"):format(tool)
  end
  return ("CLI tool `%s` writer state could not be confirmed (flock is unavailable or failed); skipping resume"):format(
    tool
  )
end

local function remember_retained(agent)
  local copy = vim.deepcopy(agent)
  if M.owned then
    M.owned[agent.key] = nil
  end
  for i, existing in ipairs(M.retain) do
    if existing.key == copy.key then
      M.retain[i] = copy
      return
    end
  end
  M.retain[#M.retain + 1] = copy
end

---@param agent sidekick.cli.WorkspaceAgent
local function record_blocked_attempt(agent)
  agent.restore_blocked = true
  local attempts = (agent.blocked_count or 0) + 1
  agent.blocked_count = attempts
  -- Neither a live writer nor an unavailable lock proves the record is invalid.
end

local function filter_panel(p, agent_keys)
  p.order = vim.tbl_filter(function(key)
    return agent_keys[key] == true
  end, p.order)
  if type(p.pinned) == "table" then
    for key in pairs(p.pinned) do
      if not agent_keys[key] then
        p.pinned[key] = nil
      end
    end
  end
  if p.active and not agent_keys[p.active] then
    p.active = p.order[1]
  end
end

---@param exiting? boolean
---@return sidekick.cli.WorkspaceState
function M.snapshot(exiting)
  local Panel = require("sidekick.cli.panel")
  local panels = Panel.snapshot()
  local wanted = {}
  for _, p in ipairs(panels) do
    for _, key in ipairs(p.order) do
      wanted[key] = true
    end
  end

  local panel_of = {}
  for _, p in ipairs(panels) do
    for _, key in ipairs(p.order) do
      panel_of[key] = p.tab.id
    end
  end

  local last_exit = exiting and { [Session.cwd({})] = {} } or nil
  if last_exit then
    for _, p in ipairs(panels) do
      last_exit[Session.cwd(p.tab)] = {}
    end
  end
  local agents = {}
  local agent_keys = {}
  for _, t in pairs(require("sidekick.cli.terminal").terminals) do
    local key = terminal_key(t)
    if wanted[key] then
      if t._sidekick_verifying then
        -- While a resumed native command is still verifying, preserve its
        -- previously confirmed saved record instead of writing an unverified id
        -- or leaving a dangling reference in `panel.order`.
        if type(t._sidekick_saved) == "table" then
          local copy = vim.deepcopy(t._sidekick_saved)
          copy.key = key
          copy.panel_id = panel_of[key] or copy.panel_id
          agents[#agents + 1] = copy
          agent_keys[key] = true
        end
      else
        local session = Session.logical(t)
        local conversation = Resume.capture_cached(t)
        local has_turn = t._sidekick_has_turn
          or session._sidekick_has_turn
          or t.forked_from ~= nil
          or session.forked_from ~= nil
        if last_exit then
          local dir = Session.cwd(t)
          last_exit[dir] = last_exit[dir] or {}
          if has_turn then
            last_exit[dir][key] = (conversation and conversation.id) or session.mux_session or t.mux_session
          end
        end
        agents[#agents + 1] = {
          key = key,
          tool = t.tool.name,
          cwd = t.cwd,
          backend = session.backend or t.mux_backend or "terminal",
          mux_session = session.mux_session or t.mux_session,
          instance_id = t.instance_id,
          title = t.title or session.title,
          conversation = conversation,
          has_turn = has_turn,
          forked_from = vim.deepcopy(t.forked_from or session.forked_from),
          status = t.status,
          panel_id = panel_of[key],
        }
        agent_keys[key] = true
      end
    end
  end
  -- Keep every panel's references consistent with `agents` so a snapshot can
  -- never fail `validate()` with a dangling panel entry.
  for _, p in ipairs(panels) do
    filter_panel(p, agent_keys)
  end
  table.sort(agents, function(a, b)
    return a.key < b.key
  end)
  return { version = version, saved_at = os.time(), agents = agents, panels = panels, last_exit = last_exit }
end

-- Keep the critical section short: no process discovery, callbacks or
-- coroutine yields between reading and atomically replacing the snapshot.
local function transaction(fn)
  local dir = vim.fn.stdpath("state") .. "/sidekick"
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/cli-workspace.lock"
  local release
  local ok, ffi = pcall(require, "ffi")
  if ok and ffi.os ~= "Windows" then
    ffi.cdef("int flock(int fd, int operation);")
    local fd, err = vim.uv.fs_open(path, "a", 384)
    if not fd then
      return nil, err
    end
    for _ = 1, 40 do
      if ffi.C.flock(fd, 6) == 0 then -- LOCK_EX | LOCK_NB, released on close or crash
        release = function()
          vim.uv.fs_close(fd)
        end
        break
      end
      vim.uv.sleep(1)
    end
    if not release then
      vim.uv.fs_close(fd)
    end
  else
    for _ = 1, 40 do
      if vim.uv.fs_mkdir(path .. ".d", 448) then
        release = function()
          vim.uv.fs_rmdir(path .. ".d")
        end
        break
      end
      vim.uv.sleep(1)
    end
  end
  if not release then
    return nil, "workspace busy"
  end
  local success, result, err = pcall(function()
    return fn(Util.get_state(state_key))
  end)
  release()
  if not success then
    return nil, result
  end
  return result, err
end

local function matches(session, saved)
  local base = Session.logical(session)
  return session.tool.name == saved.tool
    and session.instance_id == saved.instance_id
    and Session.cwd({ cwd = session.cwd }) == Session.cwd({ cwd = saved.cwd })
    and base.backend == saved.backend
end

local function as_terminal(session)
  session.hidden = true
  local state = require("sidekick.cli.state").get_state(session)
  state = require("sidekick.cli.state").attach(state, { show = false, focus = false })
  return state.terminal
end

---@param saved sidekick.cli.WorkspaceAgent
---@param discovered sidekick.cli.Session[]
---@return sidekick.cli.Terminal?
---@return string? error
---@return string? mode
---@return string? reason
---@param silent? boolean
local function restore_agent(saved, discovered, silent)
  for _, field in ipairs({ "key", "tool", "cwd", "backend", "instance_id" }) do
    if type(saved[field]) ~= "string" or saved[field] == "" then
      return nil, ("invalid saved agent field `%s`"):format(field)
    end
  end
  for _, terminal in pairs(require("sidekick.cli.terminal").terminals) do
    if matches(terminal, saved) then
      if not terminal.closed and terminal:is_running() then
        local tool = Config.tools()[saved.tool]
        local verified, reason = tool and saved.conversation and Resume.verify(tool, terminal, saved)
        if saved.conversation and (not tool or verified == false) then
          if resume_blocked(reason) then
            return nil, blocked_message(saved.tool, reason), "blocked", reason
          end
          return nil, "attached terminal conversation does not match the saved workspace"
        end
        return terminal, nil, "attached"
      end
      terminal:close()
    end
  end
  for _, session in ipairs(discovered) do
    if matches(session, saved) and (not saved.mux_session or session.mux_session == saved.mux_session) then
      local terminal = as_terminal(session)
      if terminal and terminal:is_running() then
        local tool = Config.tools()[saved.tool]
        local verified, reason = tool and saved.conversation and Resume.verify(tool, terminal, saved)
        if saved.conversation and (not tool or verified == false) then
          terminal:close()
          if resume_blocked(reason) then
            return nil, blocked_message(saved.tool, reason), "blocked", reason
          end
          return nil, "live multiplexer session conversation could not be verified"
        end
        return terminal, nil, "mux"
      end
      return nil, "live session cannot be attached inside the Sidekick panel"
    end
  end

  local tool = Config.tools()[saved.tool]
  if not tool or vim.fn.executable(tool.cmd[1]) ~= 1 then
    return nil, ("CLI tool `%s` is not installed"):format(saved.tool)
  end
  local cmd, mode = Resume.command(tool, saved)
  if not cmd then
    return nil, ("CLI tool `%s` has no exact resumable conversation id"):format(saved.tool), mode
  end
  local preflight, preflight_reason = Resume.preflight(tool, saved)
  if not preflight then
    if resume_blocked(preflight_reason) then
      return nil, blocked_message(saved.tool, preflight_reason), "blocked", preflight_reason
    end
    return nil, ("CLI tool `%s` could not verify the saved conversation id"):format(saved.tool)
  end
  if vim.fn.isdirectory(saved.cwd) ~= 1 then
    return nil, ("saved working directory no longer exists: %s"):format(saved.cwd)
  end
  local backend = Session.backends[saved.backend] and saved.backend or "terminal"
  local session = Session.new({
    tool = tool:clone({
      cmd = cmd,
      env = vim.tbl_extend("force", vim.deepcopy(tool.env or {}), Resume.env(tool, saved) or {}),
    }),
    cwd = saved.cwd,
    backend = backend,
    -- Restoring into a Sidekick panel always needs an attachable terminal
    -- session, even if the user's mux config defaults to external windows/splits.
    external = backend == "tmux" and false or nil,
    instance_id = saved.instance_id,
    title = saved.title,
    conversation = saved.conversation,
    forked_from = saved.forked_from,
    hidden = true,
  })
  local terminal = as_terminal(session)
  if not terminal or not terminal:is_running() then
    if terminal then
      terminal:close()
    end
    return nil, ("failed to start native `%s` resume command"):format(saved.tool)
  end
  -- Resuming a native command starts fast but answers slowly: the agent only
  -- writes its transcript once it is up. Waiting synchronously here froze every
  -- window in the editor, so hand the terminal back immediately and keep the
  -- tab in `starting` until the answer arrives.
  local report_async_failure = not silent and not M.worker
  local saved_copy = vim.deepcopy(saved)
  terminal._sidekick_verifying = true
  terminal._sidekick_saved = saved_copy
  local settled = false
  local sync_matched = nil
  local sync_reason = nil
  local is_async = false
  local function settle(matched, reason)
    if settled then
      return
    end
    settled = true
    terminal._sidekick_verify_error = not matched and (reason or "unknown") or nil
    terminal._sidekick_verifying = nil
    terminal._sidekick_saved = nil
    local Activity = require("sidekick.cli.activity")
    if not is_async then
      sync_matched = matched
      sync_reason = reason
      if matched then
        Activity.set(terminal, "idle")
      else
        terminal:close()
      end
      return
    end
    if matched then
      Activity.set(terminal, "idle")
      require("sidekick.cli.panel").refresh(terminal.id)
      if Config.cli.workspace.enabled and Config.cli.workspace.autosave and not M.restoring then
        M.save({ silent = true })
      end
      return
    end
    terminal:close()
    local retained = vim.deepcopy(saved_copy)
    if resume_blocked(reason) then
      record_blocked_attempt(retained)
    end
    -- The command worker reports all failures together once verification finishes.
    if report_async_failure then
      if resume_blocked(reason) then
        Util.warn(blocked_message(saved_copy.tool, reason))
      else
        Util.warn(("Native `%s` resume verification failed: %s"):format(saved_copy.tool, reason or "unknown"))
      end
    end
    remember_retained(retained)
    if Config.cli.workspace.enabled and Config.cli.workspace.autosave and not M.restoring then
      M.save({ silent = true })
    end
    require("sidekick.cli.panel").refresh()
  end
  is_async = Resume.verify_async(tool, terminal, saved, settle) == true
  if settled then
    if not sync_matched then
      if resume_blocked(sync_reason) then
        return nil, blocked_message(saved.tool, sync_reason), "blocked", sync_reason
      end
      return nil, ("Native `%s` resume verification failed: %s"):format(saved.tool, sync_reason or "unknown")
    end
  elseif not is_async then
    terminal._sidekick_verifying = nil
    terminal._sidekick_saved = nil
  end
  return terminal, nil, mode
end

local function panel_tab(saved, original, claimed)
  local tabs = vim.api.nvim_list_tabpages()
  for _, tab in ipairs(tabs) do
    if not claimed[tab] and vim.t[tab].sidekick_workspace_id == saved.tab.id then
      return tab
    end
  end
  local cwd_matches = {}
  if type(saved.tab.cwd) == "string" then
    local wanted = Session.cwd({ cwd = saved.tab.cwd })
    for _, tab in ipairs(tabs) do
      if not claimed[tab] then
        local cwd = require("sidekick.cli.panel").cwd(tab)
        if cwd and Session.cwd({ cwd = cwd }) == wanted then
          cwd_matches[#cwd_matches + 1] = tab
        end
      end
    end
  end
  if #cwd_matches == 1 then
    return cwd_matches[1]
  end
  if not Config.cli.workspace.restore_tabpages then
    return not claimed[original] and original or nil
  end
  vim.cmd.tabnew()
  local tab = vim.api.nvim_get_current_tabpage()
  vim.t[tab].sidekick_workspace_id = saved.tab.id
  return tab, true
end

local function validate(saved)
  if type(saved) ~= "table" or saved.version ~= version then
    return "incompatible workspace version"
  end
  if not vim.islist(saved.agents) or not vim.islist(saved.panels) then
    return "agents and panels must be arrays"
  end
  local keys, referenced = {}, {}
  for _, agent in ipairs(saved.agents) do
    if type(agent) ~= "table" then
      return "agent must be an object"
    end
    for _, field in ipairs({ "key", "tool", "cwd", "backend", "instance_id" }) do
      if type(agent[field]) ~= "string" or agent[field] == "" then
        return ("invalid agent field `%s`"):format(field)
      end
    end
    if keys[agent.key] then
      return "duplicate agent key"
    end
    if agent.restore_blocked ~= nil and type(agent.restore_blocked) ~= "boolean" then
      return "invalid restore_blocked flag"
    end
    if agent.forked_from ~= nil then
      if
        type(agent.forked_from) ~= "table"
        or type(agent.forked_from.provider) ~= "string"
        or agent.forked_from.provider == ""
        or type(agent.forked_from.id) ~= "string"
        or agent.forked_from.id == ""
        or (agent.forked_from.title ~= nil and type(agent.forked_from.title) ~= "string")
      then
        return "invalid fork source"
      end
    end
    keys[agent.key] = true
  end
  for _, panel in ipairs(saved.panels) do
    if
      type(panel) ~= "table"
      or type(panel.tab) ~= "table"
      or type(panel.tab.id) ~= "string"
      or not vim.islist(panel.order)
      or (panel.pinned ~= nil and type(panel.pinned) ~= "table")
    then
      return "invalid panel"
    end
    for _, key in ipairs(panel.order) do
      if type(key) ~= "string" or not keys[key] then
        return "panel references an unknown agent"
      end
      referenced[key] = true
    end
  end
  for key in pairs(keys) do
    if not referenced[key] then
      return "workspace contains an agent without a panel"
    end
  end
end

---@param opts? {silent?:boolean,exiting?:boolean}
---@return sidekick.cli.WorkspaceState?
---@return string? error
function M.save(opts)
  if M.restoring then
    return nil, "Restore in progress"
  end
  local state = M.snapshot(opts and opts.exiting)
  local owned = {}
  for _, agent in ipairs(state.agents) do
    owned[agent.key] = true
  end
  local ok, err = transaction(function(previous)
    local path = vim.fn.stdpath("state") .. "/sidekick/" .. state_key .. ".json"
    if (previous and validate(previous)) or (previous == nil and vim.uv.fs_stat(path)) then
      return nil, "existing workspace is invalid; refusing to overwrite it"
    end
    -- Merge directly from the latest disk copy. Never take ownership of tabs
    -- opened in another editor merely because they were present on disk.
    if previous and not validate(previous) then
      -- Save exit membership before merging retained failures and other editors.
      -- An empty map deliberately supersedes an older non-empty layout.
      if type(previous.last_exit) == "table" then
        state.last_exit = vim.tbl_extend("force", previous.last_exit, state.last_exit or {})
      end
      local present, panels = {}, {}
      for _, agent in ipairs(state.agents) do
        present[agent.key] = true
      end
      for _, panel in ipairs(state.panels) do
        panels[panel.tab.id] = panel
      end
      local retry = {}
      for _, a in ipairs(M.retain) do
        retry[a.key] = a
      end
      local keep = {}
      for _, agent in ipairs(previous.agents) do
        if not present[agent.key] and not (M.owned or {})[agent.key] then
          local failed = retry[agent.key]
          if failed and failed.restore_blocked and vim.deep_equal(failed.conversation, agent.conversation) then
            agent.restore_blocked = true
            agent.blocked_count = math.max(failed.blocked_count or 0, agent.blocked_count or 0)
          end
          keep[agent.key] = true
          table.insert(state.agents, agent)
        end
      end
      for _, old in ipairs(previous.panels) do
        local panel = panels[old.tab.id]
        for _, key in ipairs(old.order) do
          if keep[key] then
            if not panel then
              panel = vim.tbl_extend("force", old, { order = {}, pinned = {} })
              if not keep[panel.active] then
                panel.active = nil
              end
              panels[old.tab.id] = panel
              table.insert(state.panels, panel)
            end
            table.insert(panel.order, key)
            if old.pinned and old.pinned[key] then
              panel.pinned[key] = true
            end
          end
        end
      end
    end
    return Util.set_state(state_key, state)
  end)
  if not ok then
    Util.error("Failed to save Sidekick workspace: " .. tostring(err))
    return nil, err
  end
  M.owned = owned
  M.partial = false
  if not (opts and opts.silent) then
    Util.info(("Saved Sidekick workspace with %d agent(s)"):format(#state.agents))
  end
  return state
end

---@param agent sidekick.cli.WorkspaceAgent
local function lacks_exact_conversation(agent)
  local conversation = agent.conversation
  return type(conversation) ~= "table"
    or conversation.provider ~= agent.tool
    or conversation.resumable ~= true
    or type(conversation.id) ~= "string"
    or conversation.id == ""
    or conversation.id:sub(1, 1) == "-"
    or #conversation.id > 4096
    or conversation.id:find("[%c%s]")
end

local function pid_alive(pid)
  if type(pid) ~= "number" or pid <= 0 then
    return false
  end
  local ok, _, err = vim.uv.kill(pid, 0)
  return ok == 0 or err == "EPERM"
end

--- Session records written by Bridge RPC sessions live beside cli-workspace.json.
--- Only accept files whose name matches the canonical sid, so unrelated state
--- files can never become restore candidates.
---@param cwd? string
---@return sidekick.cli.WorkspaceAgent[]
local function persisted_agents(cwd)
  local ret = {}
  local records = Util.list_state(function(key)
    return key:match("^%S+ %x+$") or key:match("^%S+ %x+ %S+$")
  end)
  for _, record in ipairs(records) do
    local data = record.data
    if type(data.tool) == "string" and data.tool ~= "" and type(data.cwd) == "string" and data.cwd ~= "" then
      local agent_cwd = Session.cwd({ cwd = data.cwd })
      local instance_id = type(data.instance_id) == "string" and data.instance_id or ""
      local expected = Session.sid({
        tool = data.tool,
        cwd = agent_cwd,
        instance_id = instance_id ~= "" and instance_id or nil,
      })
      local conversation = data.conversation
      local agent = {
        key = record.key,
        tool = data.tool,
        cwd = agent_cwd,
        backend = "terminal",
        instance_id = instance_id,
        title = type(data.title) == "string" and data.title or nil,
        conversation = conversation,
        forked_from = type(data.forked_from) == "table" and data.forked_from or nil,
        _remote = true,
        _mtime = record.mtime or 0,
        _runtime_pid = data.runtime_pid,
      }
      if
        record.key == expected
        and (conversation == nil or (type(conversation) == "table" and type(conversation.id) == "string" and conversation.id:find(
          "%S"
        )))
        and (not cwd or agent_cwd == cwd)
        and not lacks_exact_conversation(agent)
      then
        agent._runtime_active = pid_alive(agent._runtime_pid)
        ret[#ret + 1] = agent
      end
    end
  end
  table.sort(ret, function(a, b)
    if a._mtime == b._mtime then
      return a.key < b.key
    end
    return a._mtime > b._mtime
  end)
  return ret
end

local function merge_restore_agents(saved_agents, remote_agents)
  local ret = {}
  local keys = {}
  local conversations = {}
  local function add(agent)
    local conv_key
    if type(agent.conversation) == "table" and type(agent.conversation.id) == "string" then
      conv_key = agent.tool .. "\0" .. agent.conversation.id
    end
    local existing = keys[agent.key] or (conv_key and conversations[conv_key])
    if existing then
      if agent._runtime_active then
        existing._runtime_active = true
        existing._runtime_sid = agent.key
      end
      return
    end
    keys[agent.key] = agent
    if conv_key then
      conversations[conv_key] = agent
    end
    ret[#ret + 1] = agent
  end
  for _, agent in ipairs(saved_agents) do
    agent._runtime_active = nil
    agent._runtime_sid = nil
    add(agent)
  end
  for _, agent in ipairs(remote_agents) do
    add(agent)
  end
  return ret
end

---@param saved sidekick.cli.WorkspaceState
---@param keys table<string,boolean>
---@param silent? boolean
local function discard_agents(saved, keys)
  if vim.tbl_isempty(keys) then
    return true
  end
  saved.agents = vim.tbl_filter(function(agent)
    return not keys[agent.key]
  end, saved.agents)
  for _, panel in ipairs(saved.panels) do
    panel.order = vim.tbl_filter(function(key)
      return not keys[key]
    end, panel.order)
    if keys[panel.active] then
      panel.active = panel.order[1]
    end
    if panel.pinned then
      for key in pairs(keys) do
        panel.pinned[key] = nil
      end
    end
  end
end

-- Apply only changes to records that still describe the same conversation.
local function persist_restore(agents, discarded)
  local attempted = {}
  for _, a in ipairs(agents) do
    if not a._remote then
      attempted[a.key] = a
    end
  end
  return transaction(function(latest)
    if not latest then
      return true
    end
    local invalid = validate(latest)
    if invalid then
      return nil, invalid
    end
    local remove = {}
    for _, a in ipairs(latest.agents) do
      local update = attempted[a.key]
      if update and update.instance_id == a.instance_id and vim.deep_equal(a.conversation, update.conversation) then
        remove[a.key] = discarded[a.key]
        a.restore_blocked = update.restore_blocked
        a.blocked_count = update.blocked_count
      end
    end
    discard_agents(latest, remove)
    return Util.set_state(state_key, latest)
  end)
end

local function is_blank_tab(tab)
  if not vim.api.nvim_tabpage_is_valid(tab) then
    return false
  end
  local wins = vim.tbl_filter(function(win)
    return vim.api.nvim_win_get_config(win).relative == ""
  end, vim.api.nvim_tabpage_list_wins(tab))
  if #wins ~= 1 then
    return false
  end
  local buf = vim.api.nvim_win_get_buf(wins[1])
  if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified or vim.bo[buf].buftype ~= "" then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, 2, false)
  return #lines <= 1 and (lines[1] or "") == ""
end

---@return string,fun(dir:string):boolean
function M.scope(opts)
  opts = opts or {}
  local cwd = Session.cwd({ cwd = opts.cwd })
  local scope = opts.scope or "cwd"
  if scope == "project" then
    cwd = vim.fs.root(cwd, ".git") or cwd
  end
  local prefix = cwd == "/" and "/" or cwd .. "/"
  return cwd,
    function(dir)
      if scope == "all" then
        return true
      end
      local path = Session.cwd({ cwd = dir })
      return path == cwd or (scope == "project" and vim.startswith(path, prefix))
    end
end

-- Pi creates a control id before the first prompt. Reject missing and
-- metadata-only transcripts without reading an entire conversation.
local function has_transcript(agent)
  local data = type(agent.conversation) == "table" and agent.conversation.data
  if (agent.tool ~= "pi" and agent.tool ~= "omp") or type(data) ~= "table" or type(data.path) ~= "string" then
    return true
  end
  local stat = vim.uv.fs_stat(data.path)
  if not stat or stat.type ~= "file" or stat.size == 0 then
    return false
  end
  local file = io.open(data.path, "r")
  if not file then
    return false
  end
  local head = file:read(65536) or ""
  file:close()
  return head:find('"role"%s*:%s*"user"') ~= nil or stat.size > #head
end

local function scoped_workspace(saved, opts)
  opts = opts or {}
  local cwd, matches_dir = M.scope(opts)
  local exit = opts.automatic and type(saved.last_exit) == "table" and saved.last_exit[cwd]
  local function include(agent)
    return (not opts.keys or opts.keys[agent.key]) and matches_dir(agent.cwd)
  end
  local keys = {}
  local saved_agents = vim.tbl_filter(function(agent)
    local matches = include(agent)
    if matches and opts.automatic then
      local id = not lacks_exact_conversation(agent) and agent.conversation.id or agent.mux_session
      matches = agent.has_turn ~= false
        and type(exit) == "table"
        and type(id) == "string"
        and id ~= ""
        and exit[agent.key] == id
        and has_transcript(agent)
    end
    if matches then
      keys[agent.key] = true
    end
    return matches
  end, saved.agents)
  if opts.automatic and #saved_agents == 0 then
    return {}, {}
  end
  local remote = vim.tbl_filter(function(a)
    return matches_dir(a.cwd) and (not opts.automatic or a._runtime_active)
  end, persisted_agents(opts.automatic and cwd or nil))
  for _, entry in ipairs(opts.history or {}) do
    if matches_dir(entry.cwd) and not lacks_exact_conversation(entry) then
      table.insert(remote, entry)
    end
  end
  -- Merge live writer information even when only a saved key was selected.
  local agents = vim.tbl_filter(function(agent)
    return include(agent) and (not opts.automatic or not agent._remote)
  end, merge_restore_agents(saved_agents, remote))
  local panels = vim.tbl_filter(function(panel)
    if
      #panel.order == 0
      and not opts.automatic
      and not opts.keys
      and type(panel.tab.cwd) == "string"
      and panel.tab.cwd ~= ""
      and matches_dir(panel.tab.cwd)
    then
      return true
    end
    for _, key in ipairs(panel.order) do
      if keys[key] then
        return true
      end
    end
    return false
  end, saved.panels)
  panels = vim.deepcopy(panels)

  local referenced = {}
  for _, panel in ipairs(panels) do
    if opts.automatic then
      filter_panel(panel, keys)
    end
    for _, key in ipairs(panel.order) do
      referenced[key] = true
    end
  end
  local by_dir = {}
  for _, panel in ipairs(panels) do
    if panel.tab.cwd then
      by_dir[Session.cwd({ cwd = panel.tab.cwd })] = panel
    end
  end
  for _, agent in ipairs(agents) do
    if not referenced[agent.key] then
      local dir = Session.cwd({ cwd = agent.cwd })
      local panel = by_dir[dir]
      if not panel then
        panel = {
          tab = { id = Session.instance("remote:" .. dir), cwd = dir },
          order = {},
          pinned = {},
          layout = Config.cli.win.layout,
          sizes = {},
        }
        panels[#panels + 1] = panel
        by_dir[dir] = panel
      end
      table.insert(panel.order, agent.key)
    end
  end
  return agents, panels
end

function M.candidates(opts)
  local saved = Util.get_state(state_key)
  if validate(saved) then
    saved = { agents = {}, panels = {} }
  end
  return scoped_workspace(saved, opts)
end

function M.restore(opts)
  if M.restoring then
    return { restored = 0, failed = {}, modes = {} }
  end
  local silent = opts and opts.silent
  local saved = Util.get_state(state_key)
  local invalid = validate(saved)
  if invalid then
    saved = { version = version, saved_at = os.time(), agents = {}, panels = {} }
  end
  local agents, panels = scoped_workspace(saved, opts)
  if invalid and #agents == 0 then
    if not silent then
      Util.warn("No compatible Sidekick workspace was saved: " .. invalid)
    end
    return { restored = 0, failed = {}, modes = {} }
  end
  if #agents == 0 and #panels == 0 then
    if not silent and opts and (opts.cwd or opts.scope or opts.keys) then
      Util.info("No matching sessions to restore")
    end
    return { restored = 0, failed = {}, modes = {} }
  end
  local saved_count = #agents
  local cleared_blocks = false
  if not silent then
    for _, agent in ipairs(agents) do
      if agent.restore_blocked or agent.blocked_count then
        agent.restore_blocked = nil
        agent.blocked_count = nil
        cleared_blocks = true
      end
    end
  end
  M.restoring = true
  local original = vim.api.nvim_get_current_tabpage()
  local return_tab = original
  local restored, restore_modes = {}, {}
  local blocked_agents = {}
  local first_created_restored_tab = nil
  local original_claimed = false
  local ok, result = xpcall(function()
    Session.setup()
    local discovered = Session.sessions()

    local failed, modes, discarded = {}, {}, {}
    local pending = {}
    for index, agent in ipairs(agents) do
      if M.worker and coroutine.running() == M.worker then
        if index > 1 then
          coroutine.yield(10)
        end
        while true do
          pending = vim.tbl_filter(function(t)
            return t._sidekick_verifying and not t.closed
          end, pending)
          if #pending < math.max(1, Config.cli.workspace.restore_concurrency or 2) then
            break
          end
          coroutine.yield(100)
        end
      end
      local agent_ok, terminal, err, mode, reason
      if agent._runtime_active then
        agent._runtime_active = nil
        agent._runtime_sid = nil
        agent_ok, mode, reason = true, "blocked", "active_writer"
      else
        agent_ok, terminal, err, mode, reason = pcall(restore_agent, agent, discovered, silent)
      end
      if agent_ok and terminal then
        M.owned = M.owned or {}
        M.owned[agent.key] = true
        if terminal._sidekick_verifying then
          table.insert(pending, terminal)
        end
        -- A manually reopened empty panel is still empty. Older records did
        -- not track submissions, so explicit selection remains authoritative.
        if agent.has_turn ~= false then
          terminal._sidekick_has_turn = true
          Session.logical(terminal)._sidekick_has_turn = true
        end
        restored[agent.key] = terminal
        restore_modes[agent.key] = mode
        modes[mode] = (modes[mode] or 0) + 1
      elseif agent_ok and mode == "blocked" then
        blocked_agents[agent.key] = reason or "writer_unknown"
      else
        if mode == "unsupported" and lacks_exact_conversation(agent) then
          discarded[agent.key] = true
        else
          failed[#failed + 1] = {
            agent = agent,
            error = agent_ok and (err or "unknown restore error") or tostring(terminal),
          }
        end
      end
    end

    -- Command restores complete only after every launched conversation has
    -- answered verification. Direct Lua callers receive a pending count instead.
    if M.worker and coroutine.running() == M.worker then
      while vim.iter(pending):any(function(t)
        return t._sidekick_verifying and not t.closed
      end) do
        coroutine.yield(100)
      end
    end

    for _, agent in ipairs(agents) do
      local t = restored[agent.key]
      if t and t.closed then
        restored[agent.key] = nil
        if resume_blocked(t._sidekick_verify_error) then
          blocked_agents[agent.key] = t._sidekick_verify_error
        else
          failed[#failed + 1] = { agent = agent, error = t._sidekick_verify_error or "Session closed during restore" }
        end
      end
    end
    -- Block accounting runs before the snapshot is rewritten so what is
    -- persisted matches what was actually attempted.
    local block_state_changed = cleared_blocks
    for _, agent in ipairs(agents) do
      if restored[agent.key] and not restored[agent.key]._sidekick_verifying then
        -- A successful attach/resume is proof the conflict is gone.
        if agent.restore_blocked or agent.blocked_count then
          agent.restore_blocked = nil
          agent.blocked_count = nil
          block_state_changed = true
        end
      elseif blocked_agents[agent.key] then
        local reason = blocked_agents[agent.key]
        local prev_blocked = agent.restore_blocked
        local prev_count = agent.blocked_count
        record_blocked_attempt(agent)
        if agent.restore_blocked ~= prev_blocked or agent.blocked_count ~= prev_count then
          block_state_changed = true
        end
      end
    end

    local discarded_ok, write_err = true, nil
    if block_state_changed or next(discarded) then
      discarded_ok, write_err = persist_restore(agents, discarded)
      if not discarded_ok then
        Util.error("Failed to update Sidekick workspace: " .. tostring(write_err))
      end
    end
    M.retain = {}
    for _, agent in ipairs(agents) do
      if not restored[agent.key] and not discarded[agent.key] and not agent._remote then
        remember_retained(agent)
      end
    end

    return_tab = vim.api.nvim_get_current_tabpage()
    local panel_failures = {}
    local claimed, used = {}, {}
    for _, p in ipairs(panels) do
      local panel_ok, panel_err = pcall(function()
        if
          #p.order > 0
          and not vim.iter(p.order):any(function(key)
            return restored[key] ~= nil
          end)
        then
          return
        end
        local tab, created = panel_tab(p, original, claimed)
        if tab and vim.api.nvim_tabpage_is_valid(tab) then
          claimed[tab] = true
          if tab == original then
            original_claimed = true
          end
          vim.api.nvim_set_current_tabpage(tab)
          vim.t[tab].sidekick_workspace_id = p.tab.id
          if created and type(p.tab.cwd) == "string" and vim.fn.isdirectory(p.tab.cwd) == 1 then
            vim.cmd.tcd(vim.fn.fnameescape(p.tab.cwd))
          end
          require("sidekick.cli.panel").restore(p, restored)
          local panel_has_restored = false
          for _, key in ipairs(p.order) do
            used[key] = true
            if restored[key] then
              panel_has_restored = true
            end
          end
          if created and panel_has_restored and not first_created_restored_tab then
            first_created_restored_tab = tab
          end
        else
          error("no native tabpage is available for the saved panel")
        end
      end)
      if not panel_ok then
        panel_failures[#panel_failures + 1] = tostring(panel_err)
      end
    end
    for key, terminal in pairs(restored) do
      if not used[key] and restore_modes[key] ~= "attached" then
        terminal:close()
        restored[key] = nil
        failed[#failed + 1] = { agent = { key = key, tool = terminal.tool.name }, error = "panel restore failed" }
        -- The agent came alive but had nowhere to land: keep a record of it so
        -- the next start can try again instead of losing the conversation.
        for _, agent in ipairs(saved.agents or {}) do
          if agent.key == key then
            remember_retained(agent)
            break
          end
        end
      end
    end
    local pending_count = 0
    for _, terminal in pairs(restored) do
      if terminal._sidekick_verifying then
        pending_count = pending_count + 1
      end
    end
    local restored_count = vim.tbl_count(restored) - pending_count
    local blocked_count = vim.tbl_count(blocked_agents)
    local discarded_count = vim.tbl_count(discarded)
    if not silent then
      if pending_count > 0 then
        Util.info(("Started %d agent(s); verification is pending"):format(pending_count))
      elseif #failed == 0 and blocked_count == 0 and restored_count > 0 then
        Util.info(("Restored %d Sidekick agent conversation(s)"):format(restored_count))
      elseif #failed > 0 or blocked_count > 0 then
        local lines = { ("Restored %d agent(s); %d failed:"):format(restored_count, #failed) }
        for _, failure in ipairs(failed) do
          lines[#lines + 1] = ("- %s (%s): %s"):format(
            failure.agent.title or failure.agent.tool,
            failure.agent.tool,
            failure.error
          )
        end
        if blocked_count > 0 then
          lines[#lines + 1] = ("- %d agent(s) skipped to avoid a duplicate provider writer; automatic retry is deferred"):format(
            blocked_count
          )
        end
        Util.warn(lines)
      elseif saved_count > 0 and discarded_count > 0 then
        Util.warn(("Skipped %d saved agent(s) without exact resumable conversation ids"):format(discarded_count))
      end
      if #panel_failures > 0 then
        Util.warn(("%d Sidekick panel(s) could not be restored"):format(#panel_failures))
      end
    end
    M.partial = #failed > 0 or blocked_count > 0 or #panel_failures > 0 or not discarded_ok
    return {
      restored = restored_count,
      pending = pending_count,
      failed = failed,
      modes = modes,
      panel_failures = panel_failures,
    }
  end, debug.traceback)
  M.restoring = false
  if
    ok
    and return_tab == original
    and not original_claimed
    and first_created_restored_tab
    and vim.api.nvim_tabpage_is_valid(first_created_restored_tab)
    and is_blank_tab(original)
  then
    vim.api.nvim_set_current_tabpage(first_created_restored_tab)
  elseif vim.api.nvim_tabpage_is_valid(return_tab) then
    vim.api.nvim_set_current_tabpage(return_tab)
  end
  if not ok then
    for key, terminal in pairs(restored) do
      if restore_modes[key] ~= "attached" then
        terminal:close()
      end
    end
    -- A crash mid-restore must not let the next save erase every saved agent.
    M.retain = {}
    for _, agent in ipairs(agents) do
      if not restored[agent.key] then
        remember_retained(agent)
      end
    end
    M.partial = true
    if not silent then
      Util.error("Failed to restore Sidekick workspace: " .. tostring(result))
    end
    return { restored = 0, failed = {}, modes = {} }
  end
  return result
end

function M.status()
  local state = Util.get_state(state_key)
  if type(state) ~= "table" or state.version ~= version then
    Util.info("No Sidekick workspace is saved")
    return
  end
  local blocked = 0
  for _, agent in ipairs(state.agents or {}) do
    if agent.restore_blocked then
      blocked = blocked + 1
    end
  end
  local here = Session.cwd({})
  local current = 0
  for _, agent in ipairs(state.agents or {}) do
    if Session.cwd(agent) == here then
      current = current + 1
    end
  end
  local details = { ("%d here"):format(current) }
  if blocked > 0 then
    details[#details + 1] = ("%d blocked"):format(blocked)
  end
  if #M.retain > 0 then
    details[#details + 1] = ("%d retained"):format(#M.retain)
  end
  local suffix = #details > 0 and (" (" .. table.concat(details, ", ") .. ")") or ""
  Util.info(
    ("Sidekick workspace: %d agent(s)%s, %d panel(s), saved %s"):format(
      #(state.agents or {}),
      suffix,
      #(state.panels or {}),
      os.date("%Y-%m-%d %H:%M:%S", state.saved_at or 0)
    )
  )
  return state
end

function M.clear(opts)
  if M.restoring then
    return Util.warn("Wait for the restore to finish")
  end
  opts = opts or {}
  local cwd, matches = M.scope(opts)
  if
    opts.scope == "all" and vim.fn.confirm("Clear saved layouts for all directories?", "&Clear all\n&Cancel", 2) ~= 1
  then
    return
  end
  local count = 0
  local ok, err = transaction(function(saved)
    if not saved then
      return true
    end
    if opts.scope == "all" then
      Util.del_state(state_key)
      return Util.get_state(state_key) == nil, "delete failed"
    end
    local invalid = validate(saved)
    if invalid then
      return nil, invalid
    end
    local keys = {}
    for _, a in ipairs(saved.agents) do
      if matches(a.cwd) then
        keys[a.key] = true
      end
    end
    count = vim.tbl_count(keys)
    discard_agents(saved, keys)
    for dir in pairs(type(saved.last_exit) == "table" and saved.last_exit or {}) do
      if matches(dir) then
        saved.last_exit[dir] = nil
      end
    end
    saved.panels = vim.tbl_filter(function(p)
      return #p.order > 0 or not (p.tab.cwd and matches(p.tab.cwd))
    end, saved.panels)
    return Util.set_state(state_key, saved)
  end)
  if not ok then
    return Util.error("Could not clear workspace: " .. tostring(err))
  end
  M.retain = vim.tbl_filter(function(a)
    return not matches(a.cwd)
  end, M.retain)
  Util.info(
    opts.scope == "all" and "Cleared all saved layouts" or ("Cleared %d saved agents under %s"):format(count, cwd)
  )
end

local function flush_restore_waiters()
  local waiters = M.restore_waiters
  M.restore_waiters = {}
  for _, waiter in ipairs(waiters) do
    waiter()
  end
end

-- Commands yield between launches. Direct Lua restore() retains its synchronous
-- return value for integrations that consume the detailed restore result.
function M.start_restore(opts)
  if M.restoring or M.worker then
    return Util.warn("A restore is already running")
  end
  M.worker = coroutine.create(function()
    return M.restore(opts)
  end)
  local function step()
    local ok, value = coroutine.resume(M.worker)
    if ok and coroutine.status(M.worker) ~= "dead" then
      vim.defer_fn(step, value)
      return
    end
    M.worker = nil
    M.restore_pending = false
    M.restoring = false
    if not ok then
      Util.error(tostring(value))
    end
    flush_restore_waiters()
  end
  step()
end

local function schedule_autorestore()
  local cwd = Session.cwd({})
  local saved = Util.get_state(state_key)
  local exit = type(saved) == "table" and type(saved.last_exit) == "table" and saved.last_exit[cwd]
  if M.restore_pending or type(exit) ~= "table" or not next(exit) then
    return
  end
  M.restore_pending = true
  vim.schedule(function()
    M.start_restore({ silent = true, automatic = true, cwd = cwd })
  end)
end

function M.has_saved_agents(dir)
  if not Config.cli.workspace.enabled then
    return false
  end
  local cwd = Session.cwd({ cwd = dir })
  if #persisted_agents(cwd) > 0 then
    return true
  end
  local state = Util.get_state(state_key)
  return type(state) == "table"
    and state.version == version
    and type(state.agents) == "table"
    and (
      vim.iter(state.agents):any(function(a)
        return type(a) == "table" and type(a.cwd) == "string" and Session.cwd(a) == cwd
      end)
      or vim.iter(type(state.panels) == "table" and state.panels or {}):any(function(p)
        return type(p) == "table"
          and type(p.tab) == "table"
          and type(p.order) == "table"
          and #p.order == 0
          and type(p.tab.cwd) == "string"
          and Session.cwd(p.tab) == cwd
      end)
    )
end

---@param cb fun()
---@return boolean deferred
function M.after_restore(cb)
  if M.restore_pending or M.restoring then
    M.restore_waiters[#M.restore_waiters + 1] = cb
    return true
  end
  return false
end

function M.setup()
  if M.did_setup or not Config.cli.workspace.enabled then
    return
  end
  M.did_setup = true
  local autosave = Util.debounce(function()
    if Config.cli.workspace.autosave and not M.restoring then
      M.save({ silent = true })
    end
  end, 100)
  vim.api.nvim_create_autocmd("User", {
    group = Config.augroup,
    pattern = {
      "SidekickCliActivate",
      "SidekickCliAttach",
      "SidekickCliDetach",
      "SidekickCliStatus",
      "SidekickCliTitle",
      "SidekickCliPanel",
    },
    callback = function()
      -- Do not enqueue a delayed save during restore: by the time the timer
      -- fires `restoring` may already be false and failed agents would be
      -- silently removed from the only retryable snapshot.
      if not M.restoring then
        autosave()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = Config.augroup,
    callback = function()
      if Config.cli.workspace.autosave and not M.restoring then
        M.save({ silent = true, exiting = true })
      end
    end,
  })
  if Config.cli.workspace.autorestore then
    if vim.v.vim_did_enter == 1 then
      schedule_autorestore()
    else
      vim.api.nvim_create_autocmd("VimEnter", {
        group = Config.augroup,
        once = true,
        callback = schedule_autorestore,
      })
    end
  end
end

return M
