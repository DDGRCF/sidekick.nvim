---@module 'luassert'

local AgentReference = require("sidekick.cli.agent_reference")
local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Resume = require("sidekick.cli.resume")
local Session = require("sidekick.cli.session")
local Terminal = require("sidekick.cli.terminal")
local Text = require("sidekick.text")
local Util = require("sidekick.util")

describe("cli agent references", function()
  local root
  local old = {}

  local function agent(opts)
    opts = opts or {}
    return {
      id = opts.id or "terminal: source",
      instance_id = opts.instance_id or "source123",
      title = opts.title or "Fix the parser",
      cwd = opts.cwd or "/tmp/project",
      tool = opts.tool or {
        name = opts.name or "claude",
        format = function(_, text)
          return Text.to_string(text)
        end,
      },
      conversation = opts.conversation or {
        id = opts.conversation_id or "conversation-42",
        provider = opts.provider or "claude",
        resumable = true,
      },
      is_running = opts.is_running or function()
        return true
      end,
    }
  end

  before_each(function()
    root = vim.fn.tempname()
    old.root = AgentReference.root
    old.sessions = Session.sessions
    old.snapshot = Session.snapshot
    old.terminal_sessions = Terminal.sessions
    old.active = Panel.active
    old.select = vim.ui.select
    old.input = vim.ui.input
    old.emit = Util.emit
    old.send = AgentReference.send
    old.reference = Config.cli.agent_reference
    old.capture = Resume.capture
    old.get_lines = vim.api.nvim_buf_get_lines
    AgentReference.root = root
  end)

  after_each(function()
    AgentReference.root = old.root
    Session.sessions = old.sessions
    Session.snapshot = old.snapshot
    Terminal.sessions = old.terminal_sessions
    Panel.active = old.active
    vim.ui.select = old.select
    vim.ui.input = old.input
    Util.emit = old.emit
    AgentReference.send = old.send
    Config.cli.agent_reference = old.reference
    Resume.capture = old.capture
    vim.api.nvim_buf_get_lines = old.get_lines
    vim.fn.delete(root, "rf")
  end)

  it("creates a file-like reference with agent and session identity only", function()
    local source = agent()
    source.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source.buf, 0, -1, false, { "SECRET CONVERSATION CONTENT" })

    local path = assert(AgentReference.create(source))
    local content = table.concat(vim.fn.readfile(path), "\n")

    assert.is_not_nil(content:find("Agent: `claude`", 1, true))
    assert.is_not_nil(content:find("Native conversation: `claude:conversation-42`", 1, true))
    assert.is_not_nil(content:find("Sidekick session: `terminal: source`", 1, true))
    assert.is_not_nil(content:find("--remote-expr", 1, true))
    assert.is_nil(content:find("SECRET CONVERSATION CONTENT", 1, true))
    vim.api.nvim_buf_delete(source.buf, { force = true })
  end)

  it("discovers the native conversation before creating a reference", function()
    local source = agent({ conversation = false })
    source.conversation = nil
    Resume.capture = function(session, opts)
      assert.is_true(opts.require_current)
      session.conversation = { id = "discovered-42", provider = "claude", resumable = true }
      return session.conversation
    end

    local path = assert(AgentReference.create(source))
    local content = table.concat(vim.fn.readfile(path), "\n")

    assert.is_not_nil(content:find("Session: `discovered-42`", 1, true))
    assert.is_not_nil(content:find("Native conversation: `claude:discovered-42`", 1, true))
  end)

  it("queries live output lazily by agent instance id", function()
    local source = agent()
    source.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source.buf, 0, -1, false, {
      "old line",
      "\27[31mcurrent result\27[0m",
    })
    Terminal.sessions = function()
      return { source }
    end
    Session.snapshot = function()
      return {}
    end
    Config.cli.agent_reference = { max_lines = 1, max_bytes = 4096 }
    local requested
    vim.api.nvim_buf_get_lines = function(buf, first, last, strict)
      if buf == source.buf then
        requested = { first, last }
      end
      return old.get_lines(buf, first, last, strict)
    end

    local result = AgentReference.query("source123")

    assert.is_not_nil(result:find("Agent: claude", 1, true))
    assert.is_not_nil(result:find("Session: conversation-42", 1, true))
    assert.is_not_nil(result:find("current result", 1, true))
    assert.is_nil(result:find("old line", 1, true))
    assert.is_nil(result:find("\27", 1, true))
    assert.are.same({ 1, 2 }, requested)
    vim.api.nvim_buf_delete(source.buf, { force = true })
  end)

  it("resolves terminal instance ids without discovering external sessions", function()
    local source = agent({ id = "terminal: fast-reference", instance_id = "fast-reference" })
    Terminal.terminals[source.id] = source
    Session.sessions = function()
      error("external sessions should not be discovered")
    end

    local resolved = AgentReference.resolve(source.instance_id)

    Terminal.terminals[source.id] = nil
    assert.are.equal(source, resolved)
  end)

  it("resolves attached external instance ids without rediscovering sessions", function()
    local source = agent({ id = "opencode: fast-reference", instance_id = "external-fast-reference" })
    source.backend = "opencode"
    source.external = true
    Session._attached[source.id] = source
    Session.sessions = function()
      error("external sessions should not be rediscovered")
    end

    local ok, resolved = pcall(AgentReference.resolve, source.instance_id)

    Session._attached[source.id] = nil
    assert.is_true(ok)
    assert.are.equal(source, resolved)
  end)

  it("preserves the order of the configured output tail", function()
    local source = agent()
    source.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source.buf, 0, -1, false, { "discarded", "line one", "line two", "line three" })
    Terminal.sessions = function()
      return { source }
    end
    Session.snapshot = function()
      return {}
    end
    Config.cli.agent_reference = { max_lines = 3, max_bytes = 4096 }

    local result = AgentReference.query(source.instance_id)

    assert.is_nil(result:find("discarded", 1, true))
    assert.is_not_nil(result:find("line one\nline two\nline three", 1, true))
    vim.api.nvim_buf_delete(source.buf, { force = true })
  end)

  it("does not split UTF-8 characters at the byte limit", function()
    local source = agent()
    source.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source.buf, 0, -1, false, { string.rep("é", 600) })
    Terminal.sessions = function()
      return { source }
    end
    Session.snapshot = function()
      return {}
    end
    Config.cli.agent_reference = { max_lines = 1, max_bytes = 1024 }

    local result = AgentReference.query(source.instance_id)
    local body = assert(result:match("\n\n(.+)$"))

    assert.is_true(#body <= 1024)
    assert.is_true(pcall(vim.str_utfindex, body))
    vim.api.nvim_buf_delete(source.buf, { force = true })
  end)

  it("sends only the reference to the current target agent", function()
    local source = agent()
    local sent, submitted, focused, shown, event
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    target.send = function(_, value)
      sent = value
    end
    target.submit = function()
      submitted = true
    end
    target.show = function()
      shown = true
    end
    target.focus = function()
      focused = true
    end
    Util.emit = function(name, data)
      event = { name, data }
    end

    local path = AgentReference.send(source, target)

    assert.is_not_nil(path)
    assert.is_not_nil(sent:find("running agent reference", 1, true))
    assert.is_not_nil(sent:find("agent: claude", 1, true))
    assert.is_not_nil(sent:find("session: conversation-42", 1, true))
    assert.is_not_nil(sent:find(path, 1, true))
    assert.is_true(submitted)
    assert.is_true(shown)
    assert.is_true(focused)
    assert.are.equal("SidekickCliReference", event[1])
    assert.are.equal("conversation-42", event[2].session)
  end)

  it("selects from other running agents and keeps the active agent as target", function()
    local source = agent()
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    Terminal.sessions = function()
      return { target, source }
    end
    Session.snapshot = function()
      return {}
    end
    Panel.active = function()
      return target
    end
    local selected_items, select_opts
    local select_calls = 0
    vim.ui.select = function(items, opts, cb)
      select_calls = select_calls + 1
      if select_calls == 1 then
        selected_items, select_opts = items, opts
        cb(items[1])
      else
        -- context prompt: pick the first entry (no context)
        cb(items[1], 1)
      end
    end
    vim.ui.input = function(_, cb)
      cb("")
    end
    local sent
    AgentReference.send = function(selected, current)
      sent = { selected, current }
    end

    AgentReference.select()

    assert.are.same({ source }, selected_items)
    assert.are.equal("sidekick_agent_reference", select_opts.kind)
    assert.is_string(select_opts.format_item(source))
    assert.is_table(select_opts.format_item(source, true))
    assert.is_table(select_opts.snacks.format(source))
    assert.are.same({ source, target }, sent)
  end)

  it("opens the picker without synchronous discovery and dedupes mux twins", function()
    local source = agent()
    -- the same logical agent rediscovered as a mux backend session shares the
    -- instance id and must not appear as a second entry
    local twin = agent()
    twin.backend = "zellij"
    twin.id = "zellij: claude abc source123"
    Terminal.sessions = function()
      return { source }
    end
    Session.snapshot = function()
      return { twin }
    end
    Session.sessions = function()
      error("the reference picker must never run synchronous discovery")
    end
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    Panel.active = function()
      return target
    end
    vim.ui.select = function(items, _, cb)
      cb(items[1])
    end
    vim.ui.input = function(_, cb)
      cb(nil) -- abort after the picker; only enumeration is under test
    end
    local items
    local orig_select = vim.ui.select
    vim.ui.select = function(i, _, cb)
      items = i
      cb(nil)
    end

    AgentReference.select()

    vim.ui.select = orig_select
    assert.are.same({ source }, items)
  end)

  it("merges passive snapshot entries that are not open in the panel", function()
    local external = agent({ id = "zellij: devin abc ext1", instance_id = "ext1", name = "devin" })
    Terminal.sessions = function()
      return {}
    end
    Session.snapshot = function()
      return { external }
    end
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    Panel.active = function()
      return target
    end
    local items
    vim.ui.select = function(i, _, cb)
      items = i
      cb(nil)
    end

    AgentReference.select()

    assert.are.same({ external }, items)
  end)

  it("embeds the handover note in the message and reference file", function()
    local source = agent()
    local sent
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    target.send = function(_, value)
      sent = value
    end
    target.submit = function() end

    local path = AgentReference.send(source, target, { note = "Pick up the parser fix from line 400" })

    assert.is_not_nil(sent:find("Handover note: Pick up the parser fix from line 400", 1, true))
    local content = table.concat(vim.fn.readfile(path), "\n")
    assert.is_not_nil(content:find("## Handover note", 1, true))
    assert.is_not_nil(content:find("Pick up the parser fix from line 400", 1, true))
  end)

  it("embeds a recent output snapshot only when context is requested", function()
    local source = agent()
    source.buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(source.buf, 0, -1, false, { "boot noise", "PARSER STATE: line 400 ready" })
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    target.send = function() end
    target.submit = function() end

    local plain = AgentReference.send(source, target)
    local plain_content = table.concat(vim.fn.readfile(plain), "\n")
    assert.is_nil(plain_content:find("PARSER STATE", 1, true))
    assert.is_nil(plain_content:find("## Recent output snapshot", 1, true))

    local path = AgentReference.send(source, target, { context = true })
    local content = table.concat(vim.fn.readfile(path), "\n")
    assert.is_not_nil(content:find("## Recent output snapshot", 1, true))
    assert.is_not_nil(content:find("PARSER STATE: line 400 ready", 1, true))
    vim.api.nvim_buf_delete(source.buf, { force = true })
  end)

  it("aborts the handover when the note prompt is cancelled", function()
    local source = agent()
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    local send_called = false
    AgentReference.send = function()
      send_called = true
    end
    vim.ui.input = function(_, cb)
      cb(nil) -- user pressed <esc>
    end

    AgentReference.handover_opts(source, target, {})

    assert.is_false(send_called)
  end)

  it("passes the context choice through the interactive handover flow", function()
    local source = agent()
    local target = agent({
      id = "terminal: target",
      instance_id = "target123",
      name = "codex",
      conversation_id = "target-conversation",
    })
    vim.ui.input = function(_, cb)
      cb("continue the migration")
    end
    vim.ui.select = function(items, _, cb)
      cb(items[2], 2) -- include recent output
    end
    local got
    AgentReference.send = function(sel, tgt, opts)
      got = { sel, tgt, opts }
    end

    AgentReference.handover_opts(source, target, {})

    assert.are.same(source, got[1])
    assert.are.same(target, got[2])
    assert.are.equal("continue the migration", got[3].note)
    assert.is_true(got[3].context)
  end)

  it("formats Codex references with icon, status, session, backend, and project", function()
    local source = agent({
      id = "terminal: codex",
      instance_id = "codex123",
      name = "codex",
      conversation_id = "019fe6a3-e835-7772-8959-fd1213bf1392",
      cwd = "/tmp/project",
      title = "Implement references",
    })
    source.status = "working"
    source.mux_backend = "tmux"
    local icon = Config.cli.win.tabs.icons.codex

    local native = AgentReference.format(source, false)
    local chunks = AgentReference.format(source, true)
    local rendered = table.concat(vim.tbl_map(function(chunk)
      return chunk[1]
    end, chunks))

    assert.is_not_nil(native:find(vim.trim(icon), 1, true))
    assert.is_not_nil(native:find("codex", 1, true))
    assert.is_not_nil(native:find("Implement references", 1, true))
    assert.is_not_nil(native:find("working", 1, true))
    assert.is_not_nil(native:find("[tmux]", 1, true))
    assert.is_not_nil(native:find("session 019fe6a3", 1, true))
    assert.is_not_nil(native:find("/tmp/project", 1, true))
    assert.are.equal(native, rendered)
    assert.are.equal("SidekickCliToolCodex", chunks[1][2])
    assert.are.equal("SidekickCliStatusWorking", chunks[4][2])
  end)
end)
