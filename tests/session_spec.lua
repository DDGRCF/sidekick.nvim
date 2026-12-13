---@module 'luassert'

local Config = require("sidekick.config")
local Session = require("sidekick.cli.session")

describe("cli sessions", function()
  before_each(function()
    Session.setup()
  end)

  it("reuses discovery snapshots until invalidated", function()
    local Registry = require("sidekick.cli.session.registry")
    local calls = 0
    local function discover()
      calls = calls + 1
      return { { id = "snapshot-" .. calls } }
    end

    Registry.clear()
    local first, generation = Registry.get(discover, { ttl_ms = 0 })
    local second, same_generation, refreshed = Registry.get(discover, { ttl_ms = 0 })
    Registry.invalidate()
    local third, next_generation = Registry.get(discover, { ttl_ms = 0 })
    Registry.clear()

    assert.are.equal(first, second)
    assert.are.equal(2, calls)
    assert.are.equal(generation, same_generation)
    assert.is_false(refreshed)
    assert.are_not.equal(first, third)
    assert.are.equal(generation + 1, next_generation)
  end)

  it("initializes the terminal backend for direct first-session creation", function()
    local old_backends = Session.backends
    local old_did_setup = Session.did_setup
    local old_mux_enabled = Config.cli.mux.enabled
    Session.backends = {}
    Session.did_setup = false
    Config.cli.mux.enabled = false

    local ok, session = pcall(Session.new, { tool = "codex" })

    Session.backends = old_backends
    Session.did_setup = old_did_setup
    Config.cli.mux.enabled = old_mux_enabled

    assert.is_true(ok)
    assert.are.equal("terminal", session.backend)
    session:close()
  end)

  it("disambiguates terminal buffer names for duplicate instance ids", function()
    local tool = {
      name = "sidekick-test",
      cmd = { vim.o.shell, vim.o.shellcmdflag, "exit 0" },
      config = {},
    }
    local id = tostring(vim.uv.hrtime())
    local first = Session.new({
      tool = tool,
      backend = "terminal",
      id = "duplicate-buffer-first-" .. id,
      cwd = vim.fn.getcwd(),
      instance_id = "same-instance",
      hidden = true,
    })
    local second = Session.new({
      tool = tool,
      backend = "terminal",
      id = "duplicate-buffer-second-" .. id,
      cwd = vim.fn.getcwd(),
      instance_id = "same-instance",
      hidden = true,
    })

    local first_name, second_name, first_started, second_started
    local ok, err = pcall(function()
      first:start()
      second:start()
      first_started = first.started
      second_started = second.started
      first_name = vim.api.nvim_buf_get_name(first.buf)
      second_name = vim.api.nvim_buf_get_name(second.buf)
    end)
    first:close()
    second:close()

    assert.is_true(ok, err)
    assert.is_true(first_started)
    assert.is_true(second_started)
    assert.are_not.equal(first_name, second_name)
    assert.matches("^sidekick://agent/same%-instance", first_name)
    assert.matches("^sidekick://agent/same%-instance", second_name)
  end)

  it("gives new agents of the same tool unique session ids", function()
    local first = Session.new({ tool = "codex", backend = "terminal" })
    local second = Session.new({ tool = "codex", backend = "terminal" })

    assert.are_not.equal(first.instance_id, second.instance_id)
    assert.are_not.equal(first.sid, second.sid)
    assert.matches("^codex ", first.sid)
    assert.matches("^codex ", second.sid)

    first:close()
    second:close()
  end)

  it("derives stable instance ids for discovered sessions", function()
    assert.are.equal(Session.instance("tmux 42"), Session.instance("tmux 42"))
    assert.are_not.equal(Session.instance("tmux 42"), Session.instance("tmux 43"))
  end)

  it("assigns exact provider conversation ids to managed CLIs", function()
    for _, name in ipairs({ "copilot", "pi" }) do
      local session = Session.new({ tool = name, backend = "terminal" })
      assert.are.equal(name, session.conversation.provider)
      assert.is_true(session.conversation.resumable)
      assert.is_true(require("sidekick.cli.managed_sessions").valid_id(session.conversation.id))
      assert.is_true(vim.tbl_contains(session.tool.cmd, session.conversation.id))
      session:close()
    end
  end)

  it("assigns an exact session id to new Claude sessions", function()
    local Managed = require("sidekick.cli.managed_sessions")
    local session = Session.new({ tool = "claude", backend = "terminal" })

    assert.are.equal("claude", session.conversation.provider)
    assert.is_true(session.conversation.resumable)
    assert.is_true(Managed.valid_id(session.conversation.id))
    assert.are.same(
      { "claude", "--settings", Config.get_tool("claude").cmd[3], "--session-id", session.conversation.id },
      session.tool.cmd
    )

    session:close()
  end)

  it("keeps an explicit Claude session id authoritative during capture", function()
    local Managed = require("sidekick.cli.managed_sessions")
    local tool = Config.get_tool("claude")
    local id = Managed.uuid("claude-capture")
    local conversation =
      tool.config.resume.capture(tool:clone({ cmd = { "claude", "--session-id", id } }), { pids = {} })

    assert.are.equal(id, conversation.id)
    assert.are.equal("claude", conversation.provider)
    assert.is_true(conversation.resumable)
  end)

  it("does not invent Claude ids for continue or non-persistent sessions", function()
    local adapter = Config.get_tool("claude").config.resume

    assert.is_nil(adapter.prepare({ cmd = { "claude", "--continue" } }))
    assert.is_nil(adapter.prepare({ cmd = { "claude", "--no-session-persistence" } }))
  end)

  it("keeps the legacy tool/cwd id available for discovery", function()
    local sid = Session.sid({ tool = "codex", cwd = "/tmp/project" })
    local instance = Session.sid({ tool = "codex", cwd = "/tmp/project", instance_id = "12345678" })
    assert.are.equal(sid .. " 12345678", instance)
  end)

  it("requires the exact tmux instance for ownership but allows explicit attach", function()
    local Tmux = require("sidekick.cli.session.tmux")
    local cwd = Session.cwd({ cwd = "/tmp/project" })
    local legacy = Session.sid({ tool = "codex", cwd = cwd })
    local session = setmetatable({
      tool = { name = "codex" },
      cwd = cwd,
      sid = legacy .. " 12345678",
      mux_session = legacy,
    }, { __index = Tmux })

    assert.is_false(session:is_session())
    assert.are.same({ cmd = { "tmux", "attach-session", "-t", legacy } }, session:attach())
    session.mux_session = session.sid
    assert.is_true(session:is_session())
  end)

  it("persists a wrapper title back to its mux parent", function()
    local Util = require("sidekick.util")
    local parent = Session.new({ tool = "codex", backend = "terminal", id = "title-parent" })
    parent.backend = "zellij"
    parent.mux_session = "title-zellij"
    local child = Session.new({ tool = "codex", backend = "terminal", id = "title-child", parent = parent })
    child.title = "Persist this title"

    Session.persist(child)
    child:close()

    assert.are.equal(child.title, parent.title)
    assert.are.equal(child.title, Util.get_state(parent.sid).title)
    assert.are.equal(child.title, Util.get_state(parent.mux_session).title)
    parent:close()
    Util.del_state(parent.mux_session)
  end)

  it("persists native conversation metadata through terminal wrappers", function()
    local Util = require("sidekick.util")
    local parent = Session.new({ tool = "codex", backend = "terminal", id = "conversation-parent" })
    parent.backend = "zellij"
    parent.mux_session = "conversation-zellij"
    local child = Session.new({ tool = "codex", backend = "terminal", id = "conversation-child", parent = parent })
    child.conversation = { provider = "codex", id = "chat-42", resumable = true }

    Session.persist(child)

    assert.are.same(child.conversation, parent.conversation)
    assert.are.same(child.conversation, Util.get_state(parent.sid).conversation)
    assert.are.same(child.conversation, Util.get_state(parent.mux_session).conversation)

    child:close()
    parent:close()
    Util.del_state(parent.mux_session)
  end)

  it("exposes OpenCode conversation messages to live agent references", function()
    local Util = require("sidekick.util")
    local old_curl = Util.curl
    local requested
    local requested_opts
    Util.curl = function(url, opts)
      requested = url
      requested_opts = opts
      return vim.json.encode({
        { info = { role = "user" }, parts = { { type = "text", text = "Find the bug" } } },
        {
          info = { role = "assistant" },
          parts = {
            { type = "reasoning", text = "hidden" },
            { type = "text", text = "The parser is fixed" },
          },
        },
      })
    end
    local backend = assert(Session.backends.opencode)
    local opencode = setmetatable({
      base_url = "http://127.0.0.1:12345",
      conversation = { id = "ses_abcdef1234567890", provider = "opencode" },
    }, backend)

    local ok, output = pcall(opencode.dump, opencode)

    Util.curl = old_curl
    assert.is_true(ok)
    assert.are.equal("http://127.0.0.1:12345/session/ses_abcdef1234567890/message?limit=100", requested)
    assert.are.same({ timeout_ms = 2000 }, requested_opts)
    assert.are.equal("[user]\nFind the bug\n\n[assistant]\nThe parser is fixed", output)
  end)

  it("discovers OpenCode ports without querying every listening process", function()
    local Procs = require("sidekick.cli.procs")
    local Util = require("sidekick.util")
    local old_exec, old_cwd, old_pids, old_named = Util.exec, Procs.cwd, Procs.pids, Procs.named
    Procs.named = function()
      return { 123 }
    end
    local command
    Util.exec = function(cmd)
      command = cmd
      return {
        "p123",
        "copencode",
        "n127.0.0.1:4321",
        "p456",
        "cnode",
        "n127.0.0.1:5678",
      }
    end
    Procs.cwd = function(pid)
      return "/tmp/opencode-" .. pid
    end
    Procs.pids = function(pid)
      return { pid }
    end
    local ok, sessions = pcall(Session.backends.opencode.sessions)

    Util.exec, Procs.cwd, Procs.pids, Procs.named = old_exec, old_cwd, old_pids, old_named
    assert.is_true(ok)
    assert.is_true(vim.tbl_contains(command, "-Fc"))
    assert.are.equal(1, #sessions)
    assert.are.equal(123, sessions[1].pid)
    assert.are.equal(4321, sessions[1].port)
  end)

  it("skips OpenCode port discovery when no OpenCode process is running", function()
    local Procs = require("sidekick.cli.procs")
    local Util = require("sidekick.util")
    local old_exec = Util.exec
    local old_named = Procs.named
    Procs.named = function()
      return {}
    end
    local executed = false
    Util.exec = function()
      executed = true
      return {}
    end

    local sessions = Session.backends.opencode.sessions()

    Procs.named = old_named
    Util.exec = old_exec
    assert.are.same({}, sessions)
    assert.is_false(executed)
  end)

  it("falls back to OpenCode port discovery without a proc filesystem", function()
    local Procs = require("sidekick.cli.procs")
    local Util = require("sidekick.util")
    local old_exec, old_named = Util.exec, Procs.named
    Procs.named = function()
      return nil
    end
    local executed = false
    Util.exec = function()
      executed = true
      return {}
    end

    local sessions = Session.backends.opencode.sessions()

    Procs.named = old_named
    Util.exec = old_exec
    assert.are.same({}, sessions)
    assert.is_true(executed)
  end)

  it("finds the current process by its native command name", function()
    local Procs = require("sidekick.cli.procs")
    local process = vim.api.nvim_get_proc(vim.fn.getpid())
    local pids = process and Procs.named(process.name)

    if pids then
      assert.is_true(vim.tbl_contains(pids, vim.fn.getpid()))
    end
  end)

  it("checks whether OpenCode sessions are running without process inspection", function()
    local backend = assert(Session.backends.opencode)
    local opencode = setmetatable({ pid = 42 }, backend)
    local old_kill = vim.uv.kill
    local ok, err = pcall(function()
      vim.uv.kill = function(pid, signal)
        assert.are.equal(42, pid)
        assert.are.equal(0, signal)
        return 0
      end
      assert.is_true(opencode:is_running())

      vim.uv.kill = function()
        return nil, "EPERM: operation not permitted", "EPERM"
      end
      assert.is_true(opencode:is_running())

      vim.uv.kill = function()
        return nil, "ESRCH: no such process", "ESRCH"
      end
      assert.is_false(opencode:is_running())

      opencode.pid = nil
      vim.uv.kill = function()
        error("kill should not be called without a pid")
      end
      assert.is_false(opencode:is_running())
    end)
    vim.uv.kill = old_kill
    assert.is_true(ok, err)
  end)

  it("skips process discovery when tmux has no panes", function()
    local Procs = require("sidekick.cli.procs")
    local Tmux = require("sidekick.cli.session.tmux")
    local old_panes, old_clients, old_new = Tmux.panes, Tmux.clients, Procs.new
    Tmux.panes = function()
      return {}
    end
    Tmux.clients = function()
      error("clients should not be queried without panes")
    end
    Procs.new = function()
      error("processes should not be queried without panes")
    end

    local ok, sessions = pcall(Tmux.sessions)

    Tmux.panes, Tmux.clients, Procs.new = old_panes, old_clients, old_new
    assert.is_true(ok)
    assert.are.same({}, sessions)
  end)

  it("skips process discovery when Zellij has no managed sessions", function()
    local Procs = require("sidekick.cli.procs")
    local Util = require("sidekick.util")
    local Zellij = require("sidekick.cli.session.zellij")
    local old_exec, old_get_state, old_new = Util.exec, Util.get_state, Procs.new
    Util.exec = function()
      return { "unmanaged-session" }
    end
    Util.get_state = function()
      return nil
    end
    Procs.new = function()
      error("processes should not be queried without managed sessions")
    end

    local ok, sessions = pcall(Zellij.sessions)

    Util.exec, Util.get_state, Procs.new = old_exec, old_get_state, old_new
    assert.is_true(ok)
    assert.are.same({}, sessions)
  end)

  it("addresses freshly created Zellij sessions by their sid", function()
    local Util = require("sidekick.util")
    local session = Session.new({
      tool = { name = "zellij-scroll-agent", cmd = { "true" }, config = {} },
      backend = "zellij",
    })
    local calls = {} ---@type string[][]
    local old_exec = Util.exec
    Util.exec = function(cmd)
      calls[#calls + 1] = cmd
      return {}, ""
    end

    local ok, err = pcall(function()
      assert.is_true(session:scroll_input("up", 3))
      assert.is_true(session:scroll("down"))
    end)

    Util.exec = old_exec
    assert(ok, err)
    assert.are.equal(session.sid, session.mux_session)
    assert.are.same({ "zellij", "-s", session.sid, "action", "write" }, vim.list_slice(calls[1], 1, 5))
    assert.are.equal(#("\x1b[<64;10;5M"):rep(3), #calls[1] - 5)
    assert.are.same({ "zellij", "-s", session.sid, "action", "half-page-scroll-down" }, calls[2])
  end)

  it("enters tmux copy mode before scrolling the pane", function()
    local Util = require("sidekick.util")
    local Tmux = require("sidekick.cli.session.tmux")
    local session = setmetatable({ tmux_pane_id = "%7" }, Tmux)
    local calls = {} ---@type string[][]
    local old_exec, old_pane_id = Util.exec, Tmux.pane_id
    Util.exec = function(cmd)
      calls[#calls + 1] = cmd
      return {}, ""
    end
    Tmux.pane_id = function(self)
      return self.tmux_pane_id
    end

    local ok, err = pcall(function()
      assert.is_true(session:scroll("up"))
    end)

    Util.exec, Tmux.pane_id = old_exec, old_pane_id
    assert(ok, err)
    assert.are.same(
      { "tmux", "copy-mode", "-e", "-t", "%7", ";", "send-keys", "-t", "%7", "-X", "halfpage-up" },
      calls[1]
    )
  end)

  it("does not re-run resume preparation on the mux wrapper command", function()
    local Terminal = Session.backends.terminal
    local old_start = Terminal.start
    Terminal.start = function() end
    local prepared = 0
    local tool = Config.get_tool("codex"):clone({ cmd = { "agent" } })
    tool.config = vim.tbl_extend("force", {}, tool.config, {
      resume = {
        prepare = function(t)
          prepared = prepared + 1
          return { cmd = vim.list_extend(vim.deepcopy(t.cmd), { "--managed" }) }
        end,
      },
    })
    local parent = Session.new({ tool = tool, backend = "terminal" })
    parent.start = function()
      return { cmd = { "mux", "new", ";", "set-option", "status", "off" } }
    end

    local ok, wrapper = pcall(Session.attach, parent)

    Terminal.start = old_start
    if ok then
      Session._attached[wrapper.id] = nil
      -- the attach event is sticky in `sidekick.status`; detach again so the
      -- wrapper does not leak into later summary assertions
      vim.api.nvim_exec_autocmds("User", {
        pattern = "SidekickCliDetach",
        modeline = false,
        data = { id = wrapper.id },
      })
    end
    assert(ok, wrapper)
    assert.are.equal(1, prepared)
    assert.are.same({ "mux", "new", ";", "set-option", "status", "off" }, wrapper.tool.cmd)
  end)

  it("skips managed session preparation for provider-native forks", function()
    local prepared = false
    local session = Session.new({
      tool = {
        name = "fork-agent",
        cmd = { "true" },
        config = {
          resume = {
            prepare = function()
              prepared = true
              return {
                cmd = { "true", "--managed" },
                conversation = { provider = "fork-agent", id = "managed", resumable = true },
              }
            end,
          },
        },
      },
      backend = "terminal",
      skip_resume_prepare = true,
    })

    session:close()
    assert.is_false(prepared)
  end)

  it("kills a mux session through its backend", function()
    local Session = require("sidekick.cli.session")
    local killed = {}
    -- Real backends set `M.__index = M` (see session/tmux.lua): a session's
    -- metatable IS the backend module, so without __index the session cannot
    -- see the backend's methods at all.
    local backend = {
      __index = nil,
      sessions = function()
        return {}
      end,
      attach = function(self)
        return { cmd = { "true", tostring(self.mux_session) } }
      end,
      kill = function(self)
        killed[#killed + 1] = self.mux_session
        return true
      end,
    }
    backend.__index = backend
    local old_backends = Session.backends
    local old_did_setup = Session.did_setup
    -- Register through M.register instead of writing the table directly:
    -- Session.new re-runs setup(), which would wipe a hand-rolled entry and
    -- leave the session without its kill method.
    Session.register("kill-test", backend)

    local session = Session.new({
      tool = "codex",
      backend = "kill-test",
      mux_session = "kill-me-" .. tostring(vim.uv.hrtime()),
      started = true,
      hidden = true,
    })

    local ok, err = pcall(function()
      assert.is_true(Session.kill(session))
      -- A backend without kill support reports no-op instead of erroring.
      local plain = Session.new({ tool = "codex", backend = "terminal", hidden = true })
      assert.is_false(Session.kill(plain))
      plain:close()
    end)

    assert.is_true(ok, err)
    assert.are.same({ session.mux_session }, killed)
  end)

  it("attaches by recorded mux session name even when it is not a sidekick sid", function()
    -- A session started by an earlier editor instance (or a user's own tmux
    -- invocation) has an arbitrary session name; the explicit attach path
    -- must still produce an attach command instead of silently doing nothing.
    local tmux = Session.backends and Session.backends.tmux
    if not tmux then
      return -- mux backends are unavailable in this environment
    end
    -- Inherit from the tmux module (not its base metatable): attach lives on
    -- the module table, so __index must point at it.
    local session = setmetatable({
      tool = { name = "codex", cmd = { "codex" }, config = {} },
      cwd = vim.fn.getcwd(),
      sid = "codex somehash",
      id = "tmux 424242",
      mux_session = "codex arbitrary-name-424242",
      started = true,
      tmux_pid = nil,
    }, { __index = tmux })
    local cmd = session:attach()
    assert.is_truthy(cmd)
    assert.are.same({ "tmux", "attach-session", "-t", "codex arbitrary-name-424242" }, cmd.cmd)
  end)

  it("rolls back a hidden terminal when its cwd no longer exists", function()
    local Terminal = require("sidekick.cli.terminal")
    local cwd = vim.fn.tempname() .. "/missing"
    local session = Session.new({ tool = "codex", backend = "terminal", cwd = cwd, hidden = true })

    local ok = pcall(function()
      session:start()
    end)

    assert.is_true(ok)
    assert.is_true(session.closed)
    assert.is_nil(Terminal.terminals[session.id])
  end)

  describe("zellij session discovery", function()
    local Zellij = require("sidekick.cli.session.zellij")
    local Procs = require("sidekick.cli.procs")

    local function proc(pid, cmd, env, cwd)
      return {
        pid = pid,
        cmd = cmd,
        env = env,
        cwd = cwd,
      }
    end

    local Util = require("sidekick.util")
    local old_exec, old_state, old_new
    before_each(function()
      old_exec = Util.exec
      old_state = Util.get_state
      old_new = Procs.new
    end)
    after_each(function()
      Util.exec = old_exec
      Util.get_state = old_state
      Procs.new = old_new
    end)

    it("finds an agent whose cwd matches its recorded pane cwd", function()
      Util.get_state = function(name)
        if name == "zellij-agent" then
          return { cwd = "/work", tool = "codex", instance_id = "i1" }
        end
      end
      local p = proc(100, "codex", { ZELLIJ_SESSION_NAME = "zellij-agent" }, "/work")
      Procs.new = function()
        return {
          list = function()
            return { p }
          end,
          get = function(_, pid)
            return pid == 100 and p or nil
          end,
        }
      end
      Util.exec = function(cmd)
        if cmd[1] == "zellij" and cmd[2] == "list-sessions" then
          return { "zellij-agent" }
        end
      end

      local found = Zellij.sessions()
      assert.are.equal(1, #found, "a live agent must be discovered")
      assert.are.same({ 100 }, found[1].pids)
    end)

    it("ignores a process from a different zellij session", function()
      Util.get_state = function(name)
        if name == "mine" then
          return { cwd = "/work", tool = "codex", instance_id = "i1" }
        end
      end
      local p = proc(200, "codex", { ZELLIJ_SESSION_NAME = "theirs" }, "/work")
      Procs.new = function()
        return {
          list = function()
            return { p }
          end,
          get = function(_, pid)
            return pid == 200 and p or nil
          end,
        }
      end
      Util.exec = function(cmd)
        if cmd[1] == "zellij" and cmd[2] == "list-sessions" then
          return { "mine" }
        end
      end

      assert.are.equal(0, #Zellij.sessions(), "another session's process is not ours")
    end)
  end)
end)
