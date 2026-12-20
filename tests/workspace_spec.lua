---@module 'luassert'

local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Resume = require("sidekick.cli.resume")
local Session = require("sidekick.cli.session")
local Terminal = require("sidekick.cli.terminal")
local Util = require("sidekick.util")
local Workspace = require("sidekick.cli.workspace")

describe("cli workspace", function()
  local terminal
  local saved_workspace
  local session_sessions
  local executable
  local info
  local warn
  local did_setup
  local workspace_enabled
  local workspace_autorestore
  local restore_pending
  local restore_waiters
  local retain
  local list_state
  local resume_preflight
  local tab_id

  before_each(function()
    Workspace.owned = {}
    saved_workspace = Util.get_state("cli-workspace")
    session_sessions = Session.sessions
    executable = vim.fn.executable
    info = Util.info
    warn = Util.warn
    did_setup = Workspace.did_setup
    workspace_enabled = Config.cli.workspace.enabled
    workspace_autorestore = Config.cli.workspace.autorestore
    restore_pending = Workspace.restore_pending
    restore_waiters = Workspace.restore_waiters
    retain = Workspace.retain
    list_state = Util.list_state
    resume_preflight = Resume.preflight
    tab_id = vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id
    Util.list_state = function()
      return {}
    end
    Workspace.retain = {}
  end)

  after_each(function()
    if terminal then
      Terminal.terminals[terminal.id] = nil
      Session._attached[terminal.id] = nil
      if terminal.buf and vim.api.nvim_buf_is_valid(terminal.buf) then
        vim.api.nvim_buf_delete(terminal.buf, { force = true })
      end
    end
    Panel.hide()
    Panel.panels[vim.api.nvim_get_current_tabpage()] = nil
    Session.sessions = session_sessions
    vim.fn.executable = executable
    Util.info = info
    Util.warn = warn
    Workspace.did_setup = did_setup
    Config.cli.workspace.enabled = workspace_enabled
    Config.cli.workspace.autorestore = workspace_autorestore
    Workspace.restore_pending = restore_pending
    Workspace.restore_waiters = restore_waiters
    Workspace.retain = retain or {}
    Util.list_state = list_state
    Resume.preflight = resume_preflight
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = tab_id
    Workspace.partial = false
    Workspace.restoring = false
    if saved_workspace == nil then
      Util.del_state("cli-workspace")
    else
      Util.set_state("cli-workspace", saved_workspace)
    end
    terminal = nil
  end)

  local function persisted_record(tool, cwd, instance_id, conv_id, runtime_pid, mtime)
    local key = Session.sid({ tool = tool, cwd = cwd, instance_id = instance_id })
    return {
      key = key,
      mtime = mtime or 0,
      data = {
        tool = tool,
        cwd = cwd,
        instance_id = instance_id,
        title = "Persisted " .. conv_id,
        conversation = { provider = tool, id = conv_id, resumable = true },
        runtime_pid = runtime_pid,
      },
    }
  end

  it("does not overwrite an incompatible workspace snapshot", function()
    local original = { version = 999, agents = {}, panels = {} }
    Util.set_state("cli-workspace", original)
    local error_notify = Util.error
    Util.error = function() end
    local state, err = Workspace.save({ silent = true })
    Util.error = error_notify
    assert.is_nil(state)
    assert.is_truthy(err:find("refusing to overwrite", 1, true))
    assert.are.same(original, Util.get_state("cli-workspace"))
  end)

  it("retains unopened workspaces across save and clears only the requested directory", function()
    local current = Session.cwd({})
    local other = vim.fn.tempname()
    local state = { version = 1, agents = {}, panels = {} }
    for i, cwd in ipairs({ current, other }) do
      local key = "agent" .. i
      table.insert(state.agents, { key = key, instance_id = key, cwd = cwd, tool = "codex", backend = "terminal" })
      table.insert(state.panels, { tab = { id = key, cwd = cwd }, order = { key }, pinned = { [key] = true } })
    end
    Util.set_state("cli-workspace", state)
    Workspace.save({ silent = true })
    assert.are.equal(1, #Workspace.candidates({ cwd = other }))
    require("sidekick.cli").workspace("clear")
    assert.are.equal(1, #Workspace.candidates({ cwd = other }))
    Util.set_state("cli-workspace", state)
    Workspace.clear({ cwd = other })
    assert.are.equal(0, #Workspace.candidates({ cwd = other }))
    assert.are.equal(1, #Workspace.candidates({ cwd = current }))
    assert.is_false(Workspace.has_saved_agents(other))
  end)

  it("merges changes made by another editor between restore batches", function()
    local root = Session.cwd({})
    local function snapshot(n)
      local s = { version = 1, agents = {}, panels = {} }
      for i = 1, n do
        local key = "key" .. i
        local dir = i < 3 and root or root .. "/other"
        s.agents[i] = { tool = "codex", key = key, cwd = dir, backend = "terminal", instance_id = key }
        s.panels[i] = { tab = { id = key, cwd = dir }, order = { key }, pinned = {} }
      end
      return s
    end
    Session.sessions = function()
      return {}
    end
    Util.set_state("cli-workspace", snapshot(2))
    Workspace.start_restore({ silent = true })
    assert.is_true(Workspace.restoring)
    Util.set_state("cli-workspace", snapshot(3))
    assert.is_true(vim.wait(1000, function()
      return not Workspace.restoring
    end))
    assert.are.equal(1, #Workspace.candidates({ cwd = root .. "/other" }))
    Workspace.restore({ cwd = root, silent = true })
    Util.set_state("cli-workspace", snapshot(0))
    Workspace.save({ silent = true })
    assert.are.equal(0, #Workspace.candidates({ cwd = root .. "/other" }))
  end)

  it("yields between selected resumes and releases deferred actions", function()
    local cwd = Session.cwd({})
    local first = persisted_record("codex", cwd, "app00001", "first", nil, 3)
    local second = persisted_record("codex", cwd, "app00002", "second", nil, 2)
    local skipped = persisted_record("codex", cwd, "app00003", "skip", nil, 1)
    Util.list_state = function()
      return { first, second, skipped }
    end
    Session.sessions = function()
      return {}
    end
    local seen = {}
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Resume.preflight = function(_, agent)
      table.insert(seen, agent.conversation.id)
      return false, "active_writer"
    end
    Util.del_state("cli-workspace")
    Workspace.start_restore({ keys = { [first.key] = true, [second.key] = true }, silent = true })
    local done = false
    assert.is_true(Workspace.after_restore(function()
      done = true
    end))
    assert.is_true(vim.wait(1200, function()
      return done
    end))
    assert.are.same({ "first", "second" }, seen)
    assert.is_false(Workspace.restoring)
  end)

  it("honors a live App writer when the same conversation also has a saved panel", function()
    local cwd = Session.cwd({})
    Util.set_state("cli-workspace", {
      version = 1,
      last_exit = { [cwd] = { old = "shared" } },
      agents = {
        {
          key = "old",
          tool = "codex",
          instance_id = "old",
          cwd = cwd,
          backend = "terminal",
          conversation = { id = "shared", provider = "codex", resumable = true },
        },
      },
      panels = { { tab = { id = "tab", cwd = cwd }, order = { "old" } } },
    })
    local live = persisted_record("codex", cwd, "app00001", "shared", vim.fn.getpid(), 3)
    Util.list_state = function()
      return { live }
    end
    local items = Workspace.candidates({})
    assert.are.equal(1, #items)
    assert.are.equal(live.key, items[1]._runtime_sid)
    local startup = Workspace.candidates({ automatic = true })
    assert.are.equal(1, #startup)
    assert.are.equal(live.key, startup[1]._runtime_sid)
  end)

  it("leaves workspace restore user-driven by default", function()
    assert.is_false(Config.cli.workspace.autorestore)
  end)

  it("snapshots resumable conversations and panel placement", function()
    terminal = {
      id = "workspace-agent",
      sid = "codex workspace-agent",
      instance_id = "agent0001",
      cwd = vim.fs.normalize(vim.fn.getcwd()),
      backend = "terminal",
      tool = { name = "codex", config = { resume = { "resume" } } },
      title = "Workspace agent",
      forked_from = { provider = "codex", id = "parent-conversation", title = "Parent agent" },
      status = "done",
      conversation = { provider = "codex", id = "conversation-1", resumable = true },
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return true
      end,
      wo = function() end,
    }
    Terminal.terminals[terminal.id] = terminal
    Panel.show(terminal)
    Panel.panels[vim.api.nvim_get_current_tabpage()].pinned[terminal.id] = nil
    Panel.pin(terminal.id)

    local state = Workspace.snapshot()

    assert.are.equal(1, state.version)
    assert.are.equal(1, #state.agents)
    assert.are.equal("conversation-1", state.agents[1].conversation.id)
    assert.are.same(terminal.forked_from, state.agents[1].forked_from)
    assert.are.equal("codex workspace-agent", state.panels[1].active)
    assert.is_true(state.panels[1].pinned["codex workspace-agent"])
  end)

  local providers = vim.tbl_keys(Config.cli.tools)
  table.sort(providers)
  providers[#providers + 1] = "custom-agent"
  for _, provider in ipairs(providers) do
    it("requires a real turn for " .. provider .. " across direct and mux terminals", function()
      local Activity = require("sidekick.cli.activity")
      local cwd = Session.cwd({})
      -- Model an adapter which assigns an exact id immediately, even on a blank screen.
      local tool = { name = provider, config = {} }
      terminal = {
        id = "test-" .. provider,
        sid = "sid-" .. provider,
        instance_id = "instance",
        tool = tool,
        cwd = cwd,
        backend = "terminal",
        started = true,
        buf = vim.api.nvim_create_buf(false, true),
        is_running = function()
          return true
        end,
        wo = function() end,
      }
      Terminal.terminals[terminal.id] = terminal
      Panel.show(terminal)
      for _, backend in ipairs({ "terminal", "tmux", "zellij" }) do
        terminal._sidekick_has_turn = nil
        terminal.parent = backend ~= "terminal" and { tool = tool, backend = backend, mux_session = "mux" } or nil
        local logical = Session.logical(terminal)
        logical.conversation = { provider = provider, id = "conv-" .. provider, resumable = true }
        Activity.native(terminal, "idle", { event = "SessionStart" })
        Activity.native(terminal, "working", { event = "PreInvocation" })
        Activity.input(terminal, "\r")
        local blank = Workspace.snapshot(true)
        assert.is_nil(blank.last_exit[cwd][terminal.sid])
        assert.is_false(blank.agents[1].has_turn)

        terminal._sidekick_pending_text = true
        Activity.input(terminal, "\r")
        Activity.native(terminal, "idle", { event = "SessionEnd" })
        -- Reattaching a new wrapper must retain the parent session's turn.
        if terminal.parent then
          terminal._sidekick_has_turn = nil
        end
        local used = Workspace.snapshot(true)
        assert.are.equal(logical.conversation.id, used.last_exit[cwd][terminal.sid])
        Util.set_state("cli-workspace", used)
        local agents = Workspace.candidates({ automatic = true })
        assert.are.equal(1, #agents)
        assert.are.equal(backend, agents[1].backend)
        assert.are.equal(provider, agents[1].tool)
      end
    end)
  end

  it("passes wrapper buffer and process ids to discovery for mux-backed agents", function()
    local captured
    local tool =
      { name = "custom", config = { resume = {
        capture = function(_, session)
          captured = session
        end,
      } } }
    Session.sessions = function()
      return {}
    end
    Resume.capture_cached({
      buf = 42,
      pids = { 2 },
      parent = {
        tool = tool,
        backend = "tmux",
        mux_session = "mux",
        pids = { 1 },
      },
    })
    assert.are.equal(42, captured.buf)
    assert.are.same({ 1, 2 }, captured.pids)
  end)

  it("only starts the last exit selection and leaves older sessions available to the picker", function()
    local cwd = Session.cwd({})
    local record = persisted_record("pi", cwd, "old", "historical")
    Util.list_state = function()
      return { record }
    end
    local previous = {
      version = 1,
      agents = {
        {
          key = "old",
          cwd = cwd,
          tool = "pi",
          backend = "terminal",
          instance_id = "old",
          conversation = record.data.conversation,
        },
      },
      panels = { { tab = { id = "previous", cwd = cwd }, order = { "old" } } },
      last_exit = { [cwd] = { old = "historical" }, [cwd .. "/other"] = { other = "keep" } },
    }
    Util.set_state("cli-workspace", previous)
    terminal = {
      id = "new-pi",
      sid = "pi new",
      instance_id = "new",
      cwd = cwd,
      backend = "terminal",
      tool = { name = "pi", config = {} },
      status = "idle",
      conversation = { provider = "pi", id = "new", resumable = true },
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return true
      end,
      wo = function() end,
    }
    Terminal.terminals[terminal.id] = terminal
    Panel.show(terminal)
    local auto = { automatic = true, cwd = cwd }
    local state = Workspace.save({ silent = true, exiting = true })
    assert.are.equal("keep", state.last_exit[cwd .. "/other"].other)
    assert.are.equal(0, #Workspace.candidates(auto))
    assert.are.equal(2, #Workspace.candidates({ cwd = cwd }))

    require("sidekick.cli.activity").input(terminal, "\r")
    assert.is_nil(terminal._sidekick_has_turn)
    require("sidekick.cli.activity").input(terminal, "hello\r")
    Panel.hide()
    Workspace.save({ silent = true, exiting = true })
    Workspace.save({ silent = true })
    local agents, panels = Workspace.candidates(auto)
    assert.are.equal(1, #agents)
    assert.are.equal("new", agents[1].conversation.id)
    assert.is_true(panels[1].hidden)
    assert.are.equal(agents[1].key, panels[1].active)
    Panel.remove(terminal.id)
    Workspace.save({ silent = true, exiting = true })
    assert.are.equal(0, #Workspace.candidates(auto))
  end)

  it("skips untracked history and Pi control ids without user messages", function()
    local cwd = Session.cwd({})
    local path = vim.fn.tempname()
    local session = {
      key = "pi",
      cwd = cwd,
      tool = "pi",
      backend = "terminal",
      instance_id = "new",
      conversation = { provider = "pi", id = "id", resumable = true, data = { path = path } },
    }
    local saved =
      { version = 1, agents = { session }, panels = { { tab = { id = "tab", cwd = cwd }, order = { "pi" } } } }
    local opts = { automatic = true }
    Util.set_state("cli-workspace", saved)
    assert.are.equal(0, #Workspace.candidates(opts))
    saved.last_exit = { [cwd] = { pi = "id" } }
    Util.set_state("cli-workspace", saved)
    assert.are.equal(0, #Workspace.candidates(opts))
    vim.fn.writefile({ '{"type":"session"}' }, path)
    local empty = Workspace.candidates(opts)
    vim.fn.writefile({ '{"type":"message","message":{"role":"user","content":"hello"}}' }, path, "a")
    local used = Workspace.candidates(opts)
    vim.fn.delete(path)
    assert.are.equal(0, #empty)
    assert.are.equal(1, #used)
  end)

  it("rejects malformed agents without creating placeholder tabs", function()
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = { { key = "broken", tool = "codex" } },
      panels = {},
    })
    local before = vim.tbl_count(Terminal.terminals)

    local result = Workspace.restore()

    assert.are.equal(0, result.restored)
    assert.are.equal(0, #result.failed)
    assert.are.equal(before, vim.tbl_count(Terminal.terminals))
    assert.is_false(Workspace.partial)
  end)

  it("discards agents without exact resume metadata without a persistent failure", function()
    local cwd = vim.fn.getcwd()
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "unresumable",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0001",
        },
      },
      panels = {
        {
          tab = { id = "unresumable-panel", cwd = cwd },
          order = { "unresumable" },
          pinned = { unresumable = true },
          layout = "right",
          sizes = {},
        },
      },
    })
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end

    local result = Workspace.restore()
    local state = Util.get_state("cli-workspace")

    assert.are.equal(0, result.restored)
    assert.are.equal(0, #result.failed)
    assert.is_false(Workspace.partial)
    assert.are.same({}, state.agents)
    assert.are.same({}, state.panels[1].order)
    assert.are.same({}, state.panels[1].pinned)

    local next_result = Workspace.restore()

    assert.are.equal(0, #next_result.failed)
  end)

  it("is silent when an empty workspace has nothing to restore", function()
    local messages = {}
    Util.info = function(message)
      messages[#messages + 1] = message
    end
    Util.set_state("cli-workspace", { version = 1, saved_at = os.time(), agents = {}, panels = {} })
    Session.sessions = function()
      return {}
    end

    local result = Workspace.restore()

    assert.are.equal(0, result.restored)
    assert.are.same({}, messages)
  end)

  it("scopes restore to the exact current directory and retains other directories", function()
    local tab = vim.api.nvim_get_current_tabpage()
    local original_id = vim.t[tab].sidekick_workspace_id
    local cwd = Session.cwd({})
    local child_cwd = vim.fs.joinpath(cwd, "nested")
    local other_cwd = vim.fn.tempname()
    vim.t[tab].sidekick_workspace_id = "scoped-current"
    local function agent(key, dir)
      return {
        key = key,
        tool = "codex",
        cwd = dir,
        backend = "terminal",
        instance_id = key,
      }
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        agent("current", cwd .. "/"),
        agent("child", child_cwd),
        agent("other", other_cwd),
      },
      panels = {
        {
          tab = { id = "scoped-current", cwd = cwd },
          order = { "current" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
        {
          tab = { id = "scoped-child", cwd = child_cwd },
          order = { "child" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
        {
          tab = { id = "scoped-other", cwd = other_cwd },
          order = { "other" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    Session.sessions = function()
      return {}
    end

    local result = Workspace.restore({ silent = true })
    local state = Util.get_state("cli-workspace")
    local saved_keys = {}
    for _, saved_agent in ipairs(state.agents) do
      saved_keys[saved_agent.key] = true
    end
    local tab_ids = {}
    for _, restored_tab in ipairs(vim.api.nvim_list_tabpages()) do
      local id = vim.t[restored_tab].sidekick_workspace_id
      if id then
        tab_ids[id] = true
      end
    end
    vim.t[tab].sidekick_workspace_id = original_id

    assert.are.equal(0, result.restored)
    assert.are.same({}, result.failed)
    assert.is_nil(saved_keys.current)
    assert.is_true(saved_keys.child)
    assert.is_true(saved_keys.other)
    assert.is_nil(tab_ids["scoped-child"])
    assert.is_nil(tab_ids["scoped-other"])
  end)

  it("restores persisted App sessions for the exact current directory", function()
    local cwd = Session.cwd({})
    local other_cwd = vim.fn.tempname()
    local current = persisted_record("codex", cwd, "app00001", "conv-app-current", nil, 2)
    local other = persisted_record("codex", other_cwd, "app00002", "conv-app-other", nil, 3)
    local invalid = persisted_record("codex", cwd, "app00003", "conv-invalid-key", nil, 4)
    invalid.key = "not-a-session"
    Util.list_state = function()
      return { current, other, invalid }
    end
    Util.del_state("cli-workspace")
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    local attempted = {}
    Resume.preflight = function(_, saved)
      attempted[#attempted + 1] = saved.conversation.id
      return false, "active_writer"
    end

    Workspace.restore({ silent = true })

    assert.are.same({ "conv-app-current" }, attempted)
  end)

  it("deduplicates workspace and persisted sessions by conversation", function()
    local cwd = Session.cwd({})
    local key = Session.sid({ tool = "codex", cwd = cwd, instance_id = "saved001" })
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = key,
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "saved001",
          conversation = { provider = "codex", id = "conv-shared", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "dedupe-panel", cwd = cwd },
          order = { key },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    Util.list_state = function()
      return {
        persisted_record("codex", cwd, "app00004", "conv-shared", nil, 3),
        persisted_record("codex", cwd, "app00005", "conv-app-only", nil, 2),
      }
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    local attempted = {}
    Resume.preflight = function(_, saved)
      attempted[#attempted + 1] = saved.conversation.id
      return false, "active_writer"
    end

    Workspace.restore({ silent = true })

    assert.are.same({ "conv-shared", "conv-app-only" }, attempted)
  end)

  it("does not steal a conversation from a live App RPC process", function()
    local cwd = Session.cwd({})
    Util.del_state("cli-workspace")
    Util.list_state = function()
      return { persisted_record("codex", cwd, "app00006", "conv-app-live", vim.fn.getpid(), 2) }
    end
    Session.sessions = function()
      return {}
    end
    local attempted = {}
    Resume.preflight = function(_, saved)
      attempted[#attempted + 1] = saved.conversation.id
      return true
    end

    Workspace.restore({ silent = true })

    assert.are.same({}, attempted)
    assert.is_true(Workspace.has_saved_agents())
  end)

  it("keeps the cwd of an existing tab when restoring its panel", function()
    local tab = vim.api.nvim_get_current_tabpage()
    local original_cwd = vim.fn.getcwd()
    local original_id = vim.t[tab].sidekick_workspace_id
    local saved_cwd = vim.fn.tempname()
    vim.fn.mkdir(saved_cwd, "p")
    vim.t[tab].sidekick_workspace_id = "existing-panel"
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {},
      panels = {
        {
          tab = { id = "existing-panel", cwd = saved_cwd },
          order = {},
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    Session.sessions = function()
      return {}
    end

    local result = Workspace.restore()
    local restored_cwd = vim.fn.getcwd()

    vim.t[tab].sidekick_workspace_id = original_id
    vim.cmd.tcd(vim.fn.fnameescape(original_cwd))
    vim.fn.delete(saved_cwd, "rf")
    assert.are.equal(0, #result.failed)
    assert.are.equal(original_cwd, restored_cwd)
  end)

  it("restores after VimEnter and delays pickers until restore completes", function()
    local original_restore = Workspace.restore
    local original_create_autocmd = vim.api.nvim_create_autocmd
    local original_schedule = vim.schedule
    local original_vim = vim
    local restore_calls = 0
    local restore_opts
    local vim_enter
    local scheduled = {}
    local picker_calls = 0
    Config.cli.workspace.enabled = true
    Config.cli.workspace.autorestore = true
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {},
      last_exit = { [Session.cwd({})] = { agent = "conversation" } },
      panels = { { tab = { id = "startup", cwd = Session.cwd({}) }, order = {} } },
    })
    Workspace.restore = function(opts)
      restore_calls = restore_calls + 1
      restore_opts = opts
      return { restored = 0, failed = {}, modes = {} }
    end
    vim.api.nvim_create_autocmd = function(event, opts)
      if event == "VimEnter" then
        vim_enter = opts.callback
      end
      return 1
    end
    vim.schedule = function(cb)
      scheduled[#scheduled + 1] = cb
    end

    local function setup(did_enter)
      _G.vim = setmetatable({ v = { vim_did_enter = did_enter } }, { __index = original_vim })
      Workspace.did_setup = false
      Workspace.restore_pending = false
      Workspace.restore_waiters = {}
      Workspace.setup()
      _G.vim = original_vim
    end

    setup(1)
    assert.are.equal(0, restore_calls)
    assert.is_true(Workspace.after_restore(function()
      picker_calls = picker_calls + 1
    end))
    assert.are.equal(1, #scheduled)
    scheduled[1]()
    assert.are.equal(1, restore_calls)
    assert.are.same({ silent = true, automatic = true, cwd = Session.cwd({}) }, restore_opts)
    assert.are.equal(1, picker_calls)

    restore_calls = 0
    restore_opts = nil
    picker_calls = 0
    scheduled = {}
    setup(0)
    assert.are.equal(0, restore_calls)
    assert.is_function(vim_enter)
    vim_enter()
    assert.are.equal(0, restore_calls)
    assert.are.equal(1, #scheduled)
    scheduled[1]()
    assert.are.equal(1, restore_calls)
    assert.are.same({ silent = true, automatic = true, cwd = Session.cwd({}) }, restore_opts)

    vim.api.nvim_create_autocmd = original_create_autocmd
    vim.schedule = original_schedule
    Workspace.restore = original_restore
  end)

  it("claims a different native tab for panels with the same cwd", function()
    local original = vim.api.nvim_get_current_tabpage()
    local cwd = vim.fn.getcwd()
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {},
      panels = {
        { tab = { id = "same-cwd-one", cwd = cwd }, order = {}, pinned = {}, layout = "right", sizes = {} },
        { tab = { id = "same-cwd-two", cwd = cwd }, order = {}, pinned = {}, layout = "right", sizes = {} },
      },
    })
    Session.sessions = function()
      return {}
    end

    local result = Workspace.restore()
    local found = {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
      local id = vim.t[tab].sidekick_workspace_id
      if id then
        found[id] = tab
      end
    end

    assert.are.equal(0, result.restored)
    assert.is_not_nil(found["same-cwd-one"])
    assert.is_not_nil(found["same-cwd-two"])
    assert.are_not.equal(found["same-cwd-one"], found["same-cwd-two"])
    for _, tab in pairs(found) do
      if tab ~= original and vim.api.nvim_tabpage_is_valid(tab) then
        vim.api.nvim_set_current_tabpage(tab)
        vim.cmd.tabclose()
      end
    end
    vim.api.nvim_set_current_tabpage(original)
  end)

  it("always releases the restore guard after an unexpected backend failure", function()
    Util.set_state("cli-workspace", { version = 1, saved_at = os.time(), agents = {}, panels = {} })
    Session.sessions = function()
      error("backend exploded")
    end

    local result = Workspace.restore()

    assert.are.equal(0, result.restored)
    assert.is_false(Workspace.restoring)
  end)

  it("blocks repeated automatic resumes after an active writer conflict", function()
    local tab = vim.api.nvim_get_current_tabpage()
    local original_workspace_id = vim.t[tab].sidekick_workspace_id
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    local calls = 0
    Resume.preflight = function()
      calls = calls + 1
      return false, "active_writer"
    end

    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "blocked-agent",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0001",
          conversation = { provider = "codex", id = "conversation-42", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "blocked-panel", cwd = cwd },
          order = { "blocked-agent" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[tab].sidekick_workspace_id = "blocked-panel"
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end

    local first = Workspace.restore({ silent = true })
    local saved = Util.get_state("cli-workspace")
    local second = Workspace.restore({ silent = true })

    Resume.preflight = preflight
    vim.t[tab].sidekick_workspace_id = original_workspace_id
    assert.are.equal(0, first.restored)
    assert.are.equal(0, #first.failed)
    assert.is_true(saved.agents[1].restore_blocked)
    assert.are.equal(0, second.restored)
    assert.are.equal(0, #second.failed)
    -- The second automatic restore only rechecks the provider-owned writer
    -- state; it does not start another resume process.
    assert.are.equal(2, calls)
  end)

  it("keeps a blocked agent in the snapshot across the autosave that follows", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    Resume.preflight = function()
      return false, "active_writer"
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "blocked-agent",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0001",
          conversation = { provider = "codex", id = "conversation-42", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "blocked-panel", cwd = cwd },
          order = { "blocked-agent" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "blocked-panel"

    Workspace.restore({ silent = true })
    -- The autosave that follows a restore used to rebuild the snapshot from
    -- live terminals only, which erased the blocked agent and made the next
    -- start resume whatever stale conversation was left in the file.
    local state = Workspace.save({ silent = true })

    Resume.preflight = preflight
    assert.are.equal(1, #state.agents)
    assert.are.equal("blocked-agent", state.agents[1].key)
    assert.are.equal("conversation-42", state.agents[1].conversation.id)
    assert.is_true(state.agents[1].restore_blocked)
    assert.are.equal(1, state.agents[1].blocked_count)
  end)

  it("retains an agent when writer state remains unknown", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    Resume.preflight = function()
      return false, "writer_unknown"
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "stuck-agent",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0002",
          conversation = { provider = "codex", id = "conversation-7", resumable = true },
          restore_blocked = true,
          blocked_count = 2,
        },
      },
      panels = {
        {
          tab = { id = "stuck-panel", cwd = cwd },
          order = { "stuck-agent" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "stuck-panel"

    local result = Workspace.restore({ silent = true })
    local state = Util.get_state("cli-workspace")
    Resume.preflight = preflight

    assert.are.equal(0, result.restored)
    assert.are.equal(1, #state.agents)
    assert.are.equal(3, state.agents[1].blocked_count)
    assert.are.same({ "stuck-agent" }, state.panels[1].order)
  end)

  it("forgets an agent once the writer conflict clears and it restores", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    local verify = Resume.verify
    local verify_async = Resume.verify_async
    Resume.preflight = function()
      return true
    end
    Resume.verify = function()
      return true
    end
    Resume.verify_async = function(_, _, _, cb)
      cb(true)
      return false
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "recovered-agent",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0003",
          conversation = { provider = "codex", id = "conversation-9", resumable = true },
          restore_blocked = true,
          blocked_count = 2,
        },
      },
      panels = {
        {
          tab = { id = "recovered-panel", cwd = cwd },
          order = { "recovered-agent" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "recovered-panel"

    Workspace.restore({ silent = true })
    local state = Util.get_state("cli-workspace")
    Resume.preflight = preflight
    Resume.verify = verify
    Resume.verify_async = verify_async

    assert.is_nil(state.agents[1].restore_blocked)
    assert.is_nil(state.agents[1].blocked_count)
  end)

  it("keeps active_writer blocked agents past the retry ceiling and resets count on manual restore", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    Resume.preflight = function()
      return false, "active_writer"
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "live-remote-agent",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0004",
          conversation = { provider = "codex", id = "conversation-live", resumable = true },
          restore_blocked = true,
          blocked_count = 3,
        },
      },
      panels = {
        {
          tab = { id = "live-remote-panel", cwd = cwd },
          order = { "live-remote-agent" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "live-remote-panel"

    Workspace.restore({ silent = true })
    local after_auto = Util.get_state("cli-workspace")
    assert.are.equal(1, #after_auto.agents)
    assert.is_true(after_auto.agents[1].restore_blocked)
    assert.are.equal(4, after_auto.agents[1].blocked_count)

    -- Manual restore clears previous blocked_count before retrying.
    Workspace.restore({ silent = false })
    local after_manual = Util.get_state("cli-workspace")
    Resume.preflight = preflight

    assert.are.equal(1, #after_manual.agents)
    assert.are.equal(1, after_manual.agents[1].blocked_count)
  end)

  it("keeps snapshot valid while an agent is asynchronously verifying", function()
    local cwd = vim.fs.normalize(vim.fn.getcwd())
    terminal = {
      id = "verifying-agent",
      sid = "codex verifying-agent",
      instance_id = "agent0005",
      cwd = cwd,
      backend = "terminal",
      tool = { name = "codex", config = { resume = { "resume" } } },
      title = "Verifying",
      conversation = { provider = "codex", id = "conv-verifying", resumable = true },
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      _sidekick_verifying = true,
      _sidekick_saved = {
        key = "codex verifying-agent",
        tool = "codex",
        cwd = cwd,
        backend = "terminal",
        instance_id = "agent0005",
        title = "Saved title",
        conversation = { provider = "codex", id = "conv-confirmed", resumable = true },
      },
      is_running = function()
        return true
      end,
      wo = function() end,
    }
    Terminal.terminals[terminal.id] = terminal
    Panel.show(terminal)

    local snap = Workspace.snapshot()
    assert.are.equal(1, #snap.agents)
    assert.are.equal("conv-confirmed", snap.agents[1].conversation.id)
    assert.are.same({ "codex verifying-agent" }, snap.panels[1].order)

    -- Without a saved fallback record, panel references must also be pruned so
    -- the snapshot never contains dangling panel entries.
    terminal._sidekick_saved = nil
    local pruned = Workspace.snapshot()
    assert.are.same({}, pruned.agents)
    assert.are.same({}, pruned.panels[1].order)
    assert.is_nil(pruned.panels[1].active)
  end)

  it("reconstructs a valid panel when saving retained agents with no open panels", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    Resume.preflight = function()
      return false, "active_writer"
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "retained-no-panel",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0006",
          conversation = { provider = "codex", id = "conv-retained", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "orig-panel", cwd = cwd },
          order = { "retained-no-panel" },
          pinned = { ["retained-no-panel"] = true },
          layout = "left",
          sizes = { left = { width = 90 } },
        },
      },
    })

    Workspace.restore({ silent = true })
    -- Close every live panel before saving so `Panel.snapshot()` returns `{}`.
    Panel.panels[vim.api.nvim_get_current_tabpage()] = nil
    local saved = Workspace.save({ silent = true })

    assert.are.equal(1, #saved.agents)
    assert.are.equal(1, #saved.panels)
    assert.are.equal("orig-panel", saved.panels[1].tab.id)
    assert.are.equal("left", saved.panels[1].layout)
    assert.are.same({ "retained-no-panel" }, saved.panels[1].order)
    assert.is_true(saved.panels[1].pinned["retained-no-panel"])

    -- Re-restoring the saved snapshot must pass `validate()` without errors.
    local warn = Util.warn
    local warnings = {}
    Util.warn = function(msg)
      warnings[#warnings + 1] = msg
    end
    Workspace.restore({ silent = true })
    Util.warn = warn
    Resume.preflight = preflight
    assert.are.same({}, warnings)
  end)

  it("retains an agent and marks blocked when async verification fails later", function()
    local warnings = 0
    Util.warn = function()
      warnings = warnings + 1
    end
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    local verify_async = Resume.verify_async
    local state_attach = require("sidekick.cli.state").attach
    local pending_cb
    local closed = false
    terminal = {
      id = "async-fail-term",
      sid = "codex async-fail",
      instance_id = "agent0007",
      cwd = cwd,
      backend = "terminal",
      tool = Config.tools().codex,
      conversation = { provider = "codex", id = "conv-async-fail", resumable = true },
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return not closed
      end,
      close = function(self)
        closed = true
        self.closed = true
        Terminal.terminals[self.id] = nil
      end,
      wo = function() end,
    }
    Resume.preflight = function()
      return true
    end
    Resume.verify_async = function(_, _, _, cb)
      pending_cb = cb
      return true
    end
    require("sidekick.cli.state").attach = function(st)
      Terminal.terminals[terminal.id] = terminal
      st.terminal = terminal
      return st
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "codex async-fail",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0007",
          conversation = { provider = "codex", id = "conv-async-fail", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "async-panel", cwd = cwd },
          order = { "codex async-fail" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "async-panel"

    local result = Workspace.restore({ silent = true })
    assert.are.equal(0, result.restored)
    assert.are.equal(1, result.pending)
    assert.is_function(pending_cb)

    pending_cb(false, "active_writer")

    local persisted = Util.get_state("cli-workspace")
    closed = false
    terminal.closed = nil
    pending_cb = nil
    Workspace.start_restore({ silent = true })
    local finished = false
    assert.is_true(Workspace.after_restore(function()
      finished = true
    end))
    assert.is_function(pending_cb)
    assert.is_false(finished)
    pending_cb(false, "active_writer")
    assert.is_true(vim.wait(1000, function()
      return finished
    end, 10))
    Resume.preflight = preflight
    Resume.verify_async = verify_async
    require("sidekick.cli.state").attach = state_attach

    assert.are.equal(0, warnings)
    assert.is_true(closed)
    assert.are.equal(1, #Workspace.retain)
    assert.are.equal("codex async-fail", Workspace.retain[1].key)
    assert.is_true(Workspace.retain[1].restore_blocked)
    assert.are.equal(1, #persisted.agents)
    assert.is_true(persisted.agents[1].restore_blocked)
  end)

  it("reports synchronous verification failures instead of treating a closed terminal as restored", function()
    local cwd = vim.fn.getcwd()
    local preflight = Resume.preflight
    local verify_async = Resume.verify_async
    local state_attach = require("sidekick.cli.state").attach
    local closed = false
    terminal = {
      id = "sync-fail-term",
      sid = "codex sync-fail",
      instance_id = "agent0008",
      cwd = cwd,
      backend = "terminal",
      tool = Config.tools().codex,
      conversation = { provider = "codex", id = "conv-sync-fail", resumable = true },
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return not closed
      end,
      close = function(self)
        closed = true
        self.closed = true
        Terminal.terminals[self.id] = nil
      end,
      wo = function() end,
    }
    Resume.preflight = function()
      return true
    end
    Resume.verify_async = function(_, _, _, cb)
      cb(false, "transcript mismatch")
      return false
    end
    require("sidekick.cli.state").attach = function(st)
      Terminal.terminals[terminal.id] = terminal
      st.terminal = terminal
      return st
    end
    Session.sessions = function()
      return {}
    end
    vim.fn.executable = function(cmd)
      return cmd == "codex" and 1 or executable(cmd)
    end
    Util.set_state("cli-workspace", {
      version = 1,
      saved_at = os.time(),
      agents = {
        {
          key = "codex sync-fail",
          tool = "codex",
          cwd = cwd,
          backend = "terminal",
          instance_id = "agent0008",
          conversation = { provider = "codex", id = "conv-sync-fail", resumable = true },
        },
      },
      panels = {
        {
          tab = { id = "sync-panel", cwd = cwd },
          order = { "codex sync-fail" },
          pinned = {},
          layout = "right",
          sizes = {},
        },
      },
    })
    vim.t[vim.api.nvim_get_current_tabpage()].sidekick_workspace_id = "sync-panel"

    local result = Workspace.restore({ silent = true })

    Resume.preflight = preflight
    Resume.verify_async = verify_async
    require("sidekick.cli.state").attach = state_attach

    assert.is_true(closed)
    assert.are.equal(0, result.restored)
    assert.are.equal(1, #result.failed)
    assert.is_truthy(result.failed[1].error:find("transcript mismatch", 1, true))
    assert.are.equal(1, #Workspace.retain)
  end)

  it("clears retained agents when workspace is cleared", function()
    Workspace.retain = {
      {
        key = "ghost-agent",
        tool = "codex",
        cwd = vim.fn.getcwd(),
        backend = "terminal",
        instance_id = "ghost001",
      },
    }
    Workspace.clear()
    local saved = Workspace.save({ silent = true })

    assert.are.same({}, Workspace.retain)
    assert.are.same({}, saved.agents)
  end)

  it("preserves existing live agents in the panel during manual restore", function()
    local cwd = vim.fs.normalize(vim.fn.getcwd())
    local live_a = {
      id = "live-a",
      sid = "codex live-a",
      instance_id = "live0001",
      cwd = cwd,
      backend = "terminal",
      tool = { name = "codex", config = { resume = { "resume" } } },
      title = "Live A",
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return true
      end,
      wo = function() end,
    }
    local restored_b = {
      id = "restored-b",
      sid = "codex restored-b",
      instance_id = "rest0002",
      cwd = cwd,
      backend = "terminal",
      tool = { name = "codex", config = { resume = { "resume" } } },
      title = "Restored B",
      buf = vim.api.nvim_create_buf(false, true),
      started = true,
      is_running = function()
        return true
      end,
      wo = function() end,
    }
    Terminal.terminals[live_a.id] = live_a
    Terminal.terminals[restored_b.id] = restored_b
    Panel.show(live_a)

    Panel.restore({
      tab = { id = "merge-panel", cwd = cwd },
      order = { "codex restored-b" },
      active = "codex restored-b",
      pinned = {},
      layout = "right",
      sizes = {},
    }, {
      ["codex restored-b"] = restored_b,
    })

    local p = Panel.panels[vim.api.nvim_get_current_tabpage()]
    assert.are.same({ "restored-b", "live-a" }, p.order)
    assert.are.equal("restored-b", p.active)

    Terminal.terminals[live_a.id] = nil
    Terminal.terminals[restored_b.id] = nil
    vim.api.nvim_buf_delete(live_a.buf, { force = true })
    vim.api.nvim_buf_delete(restored_b.buf, { force = true })
  end)
end)
