---@module 'luassert'

local Cli = require("sidekick.cli")
local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Session = require("sidekick.cli.session")
local Terminal = require("sidekick.cli.terminal")

--- A discovered multiplexer session that this editor has not attached. Only the
--- fields the picker and the CLI layer read are filled in.
---@param over table
local function discovered(over)
  return setmetatable(
    vim.tbl_extend("force", {
      id = "tmux 4242",
      sid = "codex my-project",
      instance_id = "inst-bg",
      tool = { name = "codex" },
      cwd = "/tmp/project",
      backend = "tmux",
      mux_backend = "tmux",
      mux_session = "codex my-project",
      is_running = function()
        return true
      end,
    }, over or {}),
    {}
  )
end

describe("background agent sessions", function()
  local original = {}
  local notifications = {}

  local function stub(name, value)
    original[name] = original[name] or {}
    original[name].value = original[name].value or (Terminal[name] or Session[name])
    Terminal[name] = value
    Session[name] = value
  end

  before_each(function()
    notifications = {}
    original = {}
    Config.cli.mux.enabled = true

    original.schedule = vim.schedule
    original.notify = vim.notify
    vim.schedule = function(cb)
      cb()
    end
    vim.notify = function(msg, level)
      notifications[#notifications + 1] = { msg = msg, level = level }
    end

    original.panels = Panel.panels
    original.terminals = Terminal.terminals
    original.session_sessions = Session.sessions
    original.session_kill = Session.kill
    original.state_attach = require("sidekick.cli.state").attach
    Panel.panels = {}
    Terminal.terminals = {}
  end)

  after_each(function()
    vim.schedule = original.schedule
    vim.notify = original.notify
    Panel.panels = original.panels
    Terminal.terminals = original.terminals
    Session.sessions = original.session_sessions
    Session.kill = original.session_kill
    require("sidekick.cli.state").attach = original.state_attach
  end)

  local function last_message()
    return notifications[#notifications] and notifications[#notifications].msg or ""
  end

  describe("picker_items", function()
    local function empty_panel()
      Panel.panels[vim.api.nvim_get_current_tabpage()] = {
        tab = vim.api.nvim_get_current_tabpage(),
        order = {},
        pinned = {},
        layout = "right",
        sizes = {},
      }
    end

    it("lists a live session this editor has not attached", function()
      empty_panel()
      Session.sessions = function()
        return { discovered() }
      end

      local items = Panel.picker_items()

      assert.are.equal(1, #items)
      assert.are.equal("tmux 4242", items[1].id)
      assert.is_true(items[1].detached)
      assert.is_truthy(items[1].label:find("codex", 1, true))
    end)

    it("skips a session that is attached here under another id", function()
      -- Terminal ids ("terminal: ...") and discovered session ids ("tmux ...")
      -- are different strings; the shared instance id is what tells the picker
      -- that the session is already on screen.
      empty_panel()
      Terminal.terminals["terminal: abc"] = {
        id = "terminal: abc",
        instance_id = "inst-bg",
        tool = { name = "codex" },
        backend = "tmux",
        mux_backend = "tmux",
        closed = false,
        close = function() end,
      }
      Session.sessions = function()
        return { discovered() }
      end

      assert.are.equal(0, #Panel.picker_items())
    end)

    it("does not duplicate a session listed as a panel tab", function()
      empty_panel()
      Panel.panels[vim.api.nvim_get_current_tabpage()].order = { "terminal: abc" }
      Terminal.terminals["terminal: abc"] = {
        id = "terminal: abc",
        instance_id = "inst-bg",
        tool = { name = "codex" },
        backend = "tmux",
        mux_backend = "tmux",
        closed = false,
        status = "idle",
        close = function() end,
      }
      Session.sessions = function()
        return { discovered() }
      end

      local items = Panel.picker_items()
      local detached = 0
      for _, item in ipairs(items) do
        if item.detached then
          detached = detached + 1
        end
      end
      assert.are.equal(0, detached)
    end)
  end)

  describe("kill", function()
    it("reports failure instead of claiming a kill that did not happen", function()
      local session = discovered()
      Session.sessions = function()
        return { session }
      end
      Session.kill = function()
        return false
      end
      Terminal.get = function()
        return nil
      end

      Cli.kill({ id = "tmux 4242", force = true })

      assert.is_truthy(last_message():find("no background process", 1, true))
    end)

    it("closes the attached client and kills the mux session", function()
      local closed, killed = false, {}
      local session = discovered()
      Session.sessions = function()
        return { session }
      end
      Session.kill = function(s)
        killed[#killed + 1] = s.id
        return true
      end
      Terminal.terminals["terminal: abc"] = {
        id = "terminal: abc",
        instance_id = "inst-bg",
        tool = { name = "codex" },
        backend = "tmux",
        mux_backend = "tmux",
        closed = false,
        close = function()
          closed = true
        end,
      }
      Terminal.get = function(id)
        return Terminal.terminals[id]
      end

      Cli.kill({ id = "terminal: abc", force = true })

      assert.is_true(closed)
      assert.are.same({ "tmux 4242" }, killed)
    end)
  end)

  describe("detach", function()
    it("hides a plain terminal without stopping the task", function()
      local hidden = false
      Terminal.terminals.plain = {
        id = "plain",
        backend = "terminal",
        hide = function()
          hidden = true
        end,
        close = function()
          error("unexpected stop")
        end,
      }
      Cli.detach("plain")
      assert.is_true(hidden)
    end)

    it("resolves an attached terminal by its recorded session name", function()
      local closed
      local terminal = {
        id = "terminal: abc",
        sid = "codex my-project",
        instance_id = "inst-bg",
        tool = { name = "codex" },
        backend = "tmux",
        mux_backend = "tmux",
        closed = false,
        close = function(self)
          closed = self.id
        end,
      }
      Terminal.terminals[terminal.id] = terminal
      Terminal.get = function(id)
        return Terminal.terminals[id]
      end

      -- `attach`/`kill` accept a sid, so `detach` must accept one too.
      Cli.detach({ id = "codex my-project" })

      assert.are.equal("terminal: abc", closed)
      assert.is_truthy(last_message():find("keeps running", 1, true))
    end)

    it("warns when nothing is attached under that name", function()
      Terminal.terminals = {}
      Terminal.get = function()
        return nil
      end

      Cli.detach({ id = "tmux 9999" })

      assert.is_truthy(last_message():find("No attached session", 1, true))
    end)
  end)

  describe("attach", function()
    it("surfaces a discovery failure instead of raising", function()
      Session.sessions = function()
        error("tmux server went away")
      end

      assert.has_no.errors(function()
        Cli.attach({ id = "tmux 4242" })
      end)
      assert.is_truthy(last_message():find("discovery failed", 1, true))
    end)

    it("focuses the existing terminal when the session is already attached", function()
      local shown, focused = false, false
      local session = discovered()
      Session.sessions = function()
        return { session }
      end
      require("sidekick.cli.state").attach = function(state)
        return state, false -- already attached
      end
      Terminal.terminals["terminal: abc"] = {
        id = "terminal: abc",
        instance_id = "inst-bg",
        tool = { name = "codex" },
        closed = false,
        show = function()
          shown = true
        end,
        is_running = function()
          return true
        end,
        focus = function()
          focused = true
        end,
      }
      Terminal.get = function(id)
        return Terminal.terminals[id]
      end

      Cli.attach({ id = "tmux 4242" })

      assert.is_true(shown)
      assert.is_true(focused)
    end)
  end)
end)
