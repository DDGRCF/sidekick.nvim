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

-- How many consecutive restores may report the same agent as blocked before the
-- entry is dropped. Without a ceiling a permanently unresumable conversation
-- (deleted transcript, provider that renamed its session layout) would occupy the
-- snapshot forever and be retried on every single start.
local max_blocked_restores = 3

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
---@field restore_blocked? boolean defer automatic retries while a provider writer conflict remains
---@field blocked_count? integer consecutive restores that reported this agent blocked
---@field panel_id? string panel (`tab.id`) this agent was last restored into

---@class sidekick.cli.WorkspaceState
---@field version integer
---@field saved_at integer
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

---@return sidekick.cli.WorkspaceState
function M.snapshot()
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

  local agents = {}
  for _, t in pairs(require("sidekick.cli.terminal").terminals) do
    local key = terminal_key(t)
    -- An unverified resume must not be persisted: its conversation id is not
    -- confirmed yet, and saving it would make the next restore resume the wrong
    -- transcript (or none at all).
    if wanted[key] and not t._sidekick_verifying then
      local session = Session.logical(t)
      agents[#agents + 1] = {
        key = key,
        tool = t.tool.name,
        cwd = t.cwd,
        backend = session.backend or t.mux_backend or "terminal",
        mux_session = session.mux_session or t.mux_session,
        instance_id = t.instance_id,
        title = t.title or session.title,
        conversation = Resume.capture_cached(t),
        forked_from = vim.deepcopy(t.forked_from or session.forked_from),
        status = t.status,
        panel_id = panel_of[key],
      }
    end
  end
  table.sort(agents, function(a, b)
    return a.key < b.key
  end)
  return { version = version, saved_at = os.time(), agents = agents, panels = panels }
end

--- Agents that were present in the previous snapshot but are not running now are
--- put back, together with the panel they belonged to. Restoring is best-effort:
--- a blocked agent must survive the save that follows it, otherwise one writer
--- conflict silently erases the conversation from every future start.
---@param state sidekick.cli.WorkspaceState
---@return sidekick.cli.WorkspaceState
local function merge_retained(state)
  if vim.tbl_isempty(M.retain) then
    return state
  end
  local present = {}
  for _, agent in ipairs(state.agents) do
    present[agent.key] = true
  end
  local panels = {}
  for _, panel in ipairs(state.panels) do
    panels[panel.tab.id] = panel
  end
  for _, agent in ipairs(M.retain) do
    if not present[agent.key] then
      present[agent.key] = true
      local copy = vim.deepcopy(agent)
      local panel = panels[copy.panel_id or ""] or state.panels[1]
      if panel then
        copy.panel_id = copy.panel_id or panel.tab.id
        if not vim.tbl_contains(panel.order, copy.key) then
          panel.order[#panel.order + 1] = copy.key
        end
      end
      state.agents[#state.agents + 1] = copy
    end
  end
  table.sort(state.agents, function(a, b)
    return a.key < b.key
  end)
  return state
end

---@param opts? {silent?:boolean}
---@return sidekick.cli.WorkspaceState?
---@return string? error
function M.save(opts)
  local state = merge_retained(M.snapshot())
  local ok, err = Util.set_state(state_key, state)
  if not ok then
    Util.error("Failed to save Sidekick workspace: " .. tostring(err))
    return nil, err
  end
  M.partial = false
  if not (opts and opts.silent) then
    Util.info(("Saved Sidekick workspace with %d agent(s)"):format(#state.agents))
  end
  return state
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
local function restore_agent(saved, discovered)
  for _, field in ipairs({ "key", "tool", "cwd", "backend", "instance_id" }) do
    if type(saved[field]) ~= "string" or saved[field] == "" then
      return nil, ("invalid saved agent field `%s`"):format(field)
    end
  end
  if saved.restore_blocked then
    -- A writer conflict must not cause another provider process to start on
    -- every automatic restore. Recheck the provider-owned state, though, so
    -- a lock released after the previous restore can recover automatically.
    local tool = Config.tools()[saved.tool]
    if not tool or not saved.conversation then
      return nil, nil, "blocked"
    end
    local ready, reason = Resume.preflight(tool, saved)
    if not ready and resume_blocked(reason) then
      return nil, blocked_message(saved.tool, reason), "blocked"
    end
    -- Either the writer is free or this is no longer a writer-state failure;
    -- allow the normal restore path to decide whether the conversation is
    -- otherwise resumable.
    saved.restore_blocked = nil
  end
  for _, terminal in pairs(require("sidekick.cli.terminal").terminals) do
    if matches(terminal, saved) then
      if not terminal.closed and terminal:is_running() then
        local tool = Config.tools()[saved.tool]
        local verified, reason = tool and saved.conversation and Resume.verify(tool, terminal, saved)
        if saved.conversation and (not tool or verified == false) then
          if resume_blocked(reason) then
            return nil, blocked_message(saved.tool, reason), "blocked"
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
            return nil, blocked_message(saved.tool, reason), "blocked"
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
      return nil, blocked_message(saved.tool, preflight_reason), "blocked"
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
  terminal._sidekick_verifying = true
  local settled = false
  local function settle(matched, reason)
    if settled then
      return
    end
    settled = true
    terminal._sidekick_verifying = nil
    local Activity = require("sidekick.cli.activity")
    if matched then
      Activity.set(terminal, "idle")
      return
    end
    terminal:close()
    if resume_blocked(reason) then
      Util.warn(blocked_message(saved.tool, reason))
    else
      Util.warn(("Native `%s` resume verification failed: %s"):format(saved.tool, reason or "unknown"))
    end
    require("sidekick.cli.panel").refresh()
  end
  Resume.verify_async(tool, terminal, saved, settle)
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

---@param saved sidekick.cli.WorkspaceState
---@param keys table<string,boolean>
---@param silent? boolean
local function discard_agents(saved, keys, silent)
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
    if panel.pinned then
      for key in pairs(keys) do
        panel.pinned[key] = nil
      end
    end
  end
  -- A dropped agent must not be merged back by the next save.
  M.retain = vim.tbl_filter(function(agent)
    return not keys[agent.key]
  end, M.retain)
  local ok, err = Util.set_state(state_key, saved)
  if not ok and not silent then
    Util.error("Failed to discard unresumable Sidekick agents: " .. tostring(err))
  end
  return ok
end

---@param opts? {silent?:boolean}
---@return {restored:integer,failed:{agent:sidekick.cli.WorkspaceAgent,error:string}[],modes:table<string,integer>} result
function M.restore(opts)
  if M.restoring then
    return { restored = 0, failed = {}, modes = {} }
  end
  local silent = opts and opts.silent
  local saved = Util.get_state(state_key)
  local invalid = validate(saved)
  if invalid then
    if not silent then
      Util.warn("No compatible Sidekick workspace was saved: " .. invalid)
    end
    return { restored = 0, failed = {}, modes = {} }
  end
  local cleared_blocks = false
  if not silent then
    for _, agent in ipairs(saved.agents or {}) do
      if agent.restore_blocked then
        agent.restore_blocked = nil
        cleared_blocks = true
      end
    end
  end
  M.restoring = true
  local original = vim.api.nvim_get_current_tabpage()
  local restored, restore_modes = {}, {}
  local blocked_agents = {}
  local ok, result = xpcall(function()
    Session.setup()
    local discovered = Session.sessions()

    local failed, modes, discarded = {}, {}, {}
    for _, agent in ipairs(saved.agents or {}) do
      local agent_ok, terminal, err, mode = pcall(restore_agent, agent, discovered)
      if agent_ok and terminal then
        restored[agent.key] = terminal
        restore_modes[agent.key] = mode
        modes[mode] = (modes[mode] or 0) + 1
      elseif agent_ok and mode == "blocked" then
        blocked_agents[agent.key] = true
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

    -- Block accounting runs before the snapshot is rewritten so what is
    -- persisted matches what was actually attempted.
    local block_state_changed = cleared_blocks
    local unrecoverable = {}
    for _, agent in ipairs(saved.agents or {}) do
      if restored[agent.key] then
        -- A successful attach/resume is proof the conflict is gone.
        if agent.restore_blocked or agent.blocked_count then
          agent.restore_blocked = nil
          agent.blocked_count = nil
          block_state_changed = true
        end
      elseif blocked_agents[agent.key] then
        -- A provider writer conflict is usually transient (another nvim or a
        -- mux pane owns the conversation), so the flag stops the automatic
        -- restore from spawning a duplicate writer on every start. The ceiling
        -- stops a permanently unopenable conversation from being retried
        -- forever: it is dropped instead of failing on every launch.
        local attempts = (agent.blocked_count or 0) + 1
        if attempts >= max_blocked_restores then
          unrecoverable[agent.key] = true
          discarded[agent.key] = true
        end
        if not agent.restore_blocked or agent.blocked_count ~= attempts then
          agent.restore_blocked = true
          agent.blocked_count = attempts
          block_state_changed = true
        end
      end
    end

    -- These entries can never be resumed after the process has exited. Persist
    -- their removal before restoring panels so they cannot fail on every startup.
    local discarded_ok = discard_agents(saved, discarded, silent)

    -- Everything the restore could not bring up is retained verbatim, so the
    -- autosave that follows cannot delete the only record of a conversation that
    -- failed for a transient reason. Agents that were restored successfully are
    -- deliberately absent: closing one must remove it for good. The block
    -- ceiling and `:Sidekick cli workspace clear` bound how long a permanently
    -- broken entry can survive.
    M.retain = {}
    for _, agent in ipairs(saved.agents or {}) do
      if not restored[agent.key] then
        M.retain[#M.retain + 1] = vim.deepcopy(agent)
      end
    end

    if block_state_changed then
      local blocks_ok, blocks_err = Util.set_state(state_key, saved)
      if not blocks_ok and not silent then
        Util.error("Failed to persist blocked Sidekick agents: " .. tostring(blocks_err))
      end
    end

    local panel_failures = {}
    local claimed, used = {}, {}
    for _, p in ipairs(saved.panels or {}) do
      local panel_ok, panel_err = pcall(function()
        local tab, created = panel_tab(p, original, claimed)
        if tab and vim.api.nvim_tabpage_is_valid(tab) then
          claimed[tab] = true
          vim.api.nvim_set_current_tabpage(tab)
          vim.t[tab].sidekick_workspace_id = p.tab.id
          if created and type(p.tab.cwd) == "string" and vim.fn.isdirectory(p.tab.cwd) == 1 then
            vim.cmd.tcd(vim.fn.fnameescape(p.tab.cwd))
          end
          require("sidekick.cli.panel").restore(p, restored)
          for _, key in ipairs(p.order) do
            used[key] = true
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
            M.retain[#M.retain + 1] = vim.deepcopy(agent)
            break
          end
        end
      end
    end
    local restored_count = vim.tbl_count(restored)
    local blocked_count = vim.tbl_count(blocked_agents)
    if not silent then
      if #failed == 0 and restored_count > 0 then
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
        if not vim.tbl_isempty(unrecoverable) then
          lines[#lines + 1] = ("- %d agent(s) dropped after %d failed restores"):format(
            vim.tbl_count(unrecoverable),
            max_blocked_restores
          )
        end
        Util.warn(lines)
      end
      if #panel_failures > 0 then
        Util.warn(("%d Sidekick panel(s) could not be restored"):format(#panel_failures))
      end
    end
    M.partial = #failed > 0 or blocked_count > 0 or #panel_failures > 0 or not discarded_ok
    return { restored = restored_count, failed = failed, modes = modes, panel_failures = panel_failures }
  end, debug.traceback)
  M.restoring = false
  if vim.api.nvim_tabpage_is_valid(original) then
    vim.api.nvim_set_current_tabpage(original)
  end
  if not ok then
    for key, terminal in pairs(restored) do
      if restore_modes[key] ~= "attached" then
        terminal:close()
      end
    end
    -- A crash mid-restore must not let the next save erase every saved agent.
    M.retain = {}
    for _, agent in ipairs(saved.agents or {}) do
      if not restored[agent.key] then
        M.retain[#M.retain + 1] = vim.deepcopy(agent)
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
  Util.info(
    ("Sidekick workspace: %d agent(s), %d panel(s), saved %s"):format(
      #(state.agents or {}),
      #(state.panels or {}),
      os.date("%Y-%m-%d %H:%M:%S", state.saved_at or 0)
    )
  )
  return state
end

function M.clear()
  Util.del_state(state_key)
  M.partial = false
  Util.info("Cleared the saved Sidekick workspace")
end

local function autorestore()
  if not M.restoring and Util.get_state(state_key) then
    M.restore({ silent = true })
  end
end

local function flush_restore_waiters()
  local waiters = M.restore_waiters
  M.restore_waiters = {}
  for _, waiter in ipairs(waiters) do
    waiter()
  end
end

local function schedule_autorestore()
  if M.restore_pending or not Util.get_state(state_key) then
    return
  end
  M.restore_pending = true
  vim.schedule(function()
    autorestore()
    M.restore_pending = false
    flush_restore_waiters()
  end)
end

function M.has_saved_agents()
  local state = Util.get_state(state_key)
  return Config.cli.workspace.enabled
    and type(state) == "table"
    and state.version == version
    and type(state.agents) == "table"
    and #state.agents > 0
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
    if Config.cli.workspace.autosave and not M.restoring and not M.partial then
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
      if Config.cli.workspace.autosave and not M.restoring and not M.partial then
        M.save({ silent = true })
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
