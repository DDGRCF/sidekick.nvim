---@module 'luassert'

local RemoteBridge = require("sidekick.cli.remote_bridge")

describe("cli remote_bridge", function()
  local tmp_dir

  before_each(function()
    tmp_dir = vim.fn.tempname()
    vim.fn.mkdir(tmp_dir, "p")
  end)

  after_each(function()
    local cur = vim.api.nvim_get_current_buf()
    vim.diagnostic.reset(nil, cur)
    vim.fn.delete(tmp_dir, "rf")
  end)

  it("snapshots relative file, cursor line, open buffers, and sorted diagnostics", function()
    local file_path = vim.fs.joinpath(tmp_dir, "src", "main.lua")
    vim.fn.mkdir(vim.fs.dirname(file_path), "p")
    vim.fn.writefile({ "local a = 1", "local b = 2", "local c = 3" }, file_path)

    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, file_path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "local b = 2", "local c = 3" })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 2, 4 })

    local ns = vim.api.nvim_create_namespace("test_remote_bridge")
    vim.diagnostic.set(ns, buf, {
      { lnum = 2, col = 0, severity = vim.diagnostic.severity.WARN, message = "unused c", source = "lua_ls" },
      { lnum = 0, col = 6, severity = vim.diagnostic.severity.ERROR, message = "bad a", source = "lua_ls" },
    })

    local snap = RemoteBridge.snapshot(tmp_dir)
    vim.diagnostic.reset(ns, buf)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })

    assert.are.equal(vim.fs.normalize(tmp_dir), snap.cwd)
    assert.are.equal("src/main.lua", snap.file)
    assert.are.equal(2, snap.line)
    assert.are.equal(5, snap.col)
    assert.is_true(vim.tbl_contains(snap.open_buffers, "src/main.lua"))
    assert.are.equal(2, #snap.diagnostics)
    assert.are.equal("error", snap.diagnostics[1].severity)
    assert.are.equal(1, snap.diagnostics[1].line)
    assert.are.equal("bad a", snap.diagnostics[1].message)
    assert.are.equal("warn", snap.diagnostics[2].severity)
    assert.are.equal("unused c", snap.diagnostics[2].message)
  end)

  it("falls back to normal code window when active buffer is a terminal", function()
    local file_path = vim.fs.joinpath(tmp_dir, "lib", "app.lua")
    vim.fn.mkdir(vim.fs.dirname(file_path), "p")
    vim.fn.writefile({ "return { ok = true }", "local x = 1" }, file_path)

    local code_buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(code_buf, file_path)
    vim.api.nvim_buf_set_lines(code_buf, 0, -1, false, { "return { ok = true }", "local x = 1" })
    vim.api.nvim_set_current_buf(code_buf)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    vim.cmd("vsplit")
    local term_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[term_buf].buftype = "nofile"
    vim.api.nvim_set_current_buf(term_buf)

    local snap = RemoteBridge.snapshot(tmp_dir)
    pcall(vim.api.nvim_win_close, 0, true)
    pcall(vim.api.nvim_buf_delete, term_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, code_buf, { force = true })

    assert.are.equal("lib/app.lua", snap.file)
    assert.are.equal(2, snap.line)
  end)

  it("rejects unknown or missing tools in open_conversation", function()
    local empty_res = RemoteBridge.open_conversation({})
    assert.is_false(empty_res.ok)
    assert.is_string(empty_res.error)

    local unknown_res = RemoteBridge.open_conversation({ tool = "unknown_agent_xyz", cwd = tmp_dir })
    assert.is_false(unknown_res.ok)
    assert.is_truthy(unknown_res.error:find("unknown tool", 1, true))
  end)

  describe("open_conversation live-writer guard", function()
    local Session = require("sidekick.cli.session")
    local State = require("sidekick.cli.state")
    local Resume = require("sidekick.cli.resume")
    local Util = require("sidekick.util")

    local orig = {}
    local calls

    before_each(function()
      calls = { attach = {}, new = 0, errors = {} }
      orig.schedule = vim.schedule
      orig.sessions = Session.sessions
      orig.capture = Resume.capture
      orig.preflight = Resume.preflight
      orig.command = Resume.command
      orig.env = Resume.env
      orig.get_state = State.get_state
      orig.attach = State.attach
      orig.new = Session.new
      orig.error = Util.error
      orig.attached = Session._attached

      vim.schedule = function(cb)
        cb()
      end
      Session._attached = {}
      RemoteBridge._opening = {}
      Session.sessions = function()
        return {}
      end
      Resume.capture = function()
        return nil
      end
      Resume.preflight = function()
        return false
      end
      Resume.command = function()
        return { "codex", "resume", "x" }, "exact"
      end
      Resume.env = function()
        return nil
      end
      State.get_state = function(s)
        s.is_running = s.is_running or function()
          return true
        end
        return { session = s }
      end
      State.attach = function(state)
        calls.attach[#calls.attach + 1] = state.session
        return state
      end
      Session.new = function(opts)
        calls.new = calls.new + 1
        return { id = "new-session", conversation = opts.conversation }
      end
      Util.error = function(msg)
        calls.errors[#calls.errors + 1] = msg
      end
    end)

    after_each(function()
      vim.schedule = orig.schedule
      Session.sessions = orig.sessions
      Resume.capture = orig.capture
      Resume.preflight = orig.preflight
      Resume.command = orig.command
      Resume.env = orig.env
      State.get_state = orig.get_state
      State.attach = orig.attach
      Session.new = orig.new
      Util.error = orig.error
      Session._attached = orig.attached
      RemoteBridge._opening = {}
    end)

    it("reports a failed reuse synchronously even when scheduling is delayed", function()
      vim.schedule = function() end
      Session._attached = {
        s = {
          id = "s",
          tool = { name = "codex" },
          conversation = { id = "conv" },
          is_running = function()
            return false
          end,
        },
      }
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv" })
      assert.is_false(res.ok)
      assert.are.equal(1, #calls.attach)
      assert.are.equal(0, calls.new)
    end)

    it("attaches a live mux session with matching conversation instead of spawning", function()
      local mux_sess = { id = "tmux 1", tool = { name = "codex" }, conversation = { id = "conv-1" } }
      Session.sessions = function()
        return { mux_sess }
      end
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(1, #calls.attach)
      assert.are.equal(mux_sess, calls.attach[1])
      assert.are.equal(0, calls.new)
      assert.are.equal(0, #calls.errors)
    end)

    it("captures the conversation from a live mux process when metadata is missing", function()
      local mux_sess = { id = "tmux 1", tool = { name = "codex" } }
      Session.sessions = function()
        return { mux_sess }
      end
      Resume.capture = function()
        mux_sess.conversation = { id = "conv-1" }
        return mux_sess.conversation
      end
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(1, #calls.attach)
      assert.are.equal(mux_sess, calls.attach[1])
      assert.are.equal(0, calls.new)
    end)

    it("refuses to launch a fresh process without an exact resume command", function()
      Resume.command = function()
        return nil, "unsupported"
      end
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv" })
      assert.is_false(res.ok)
      assert.are.equal(0, calls.new)
    end)

    it("reports an immediate launch failure to the caller", function()
      State.attach = function()
        error("launch failed")
      end
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv" })
      assert.is_false(res.ok)
      assert.is_truthy(res.error:find("launch failed", 1, true))
      assert.is_nil(next(RemoteBridge._opening))
    end)

    it("spawns a resume when no live process matches the conversation", function()
      local mux_sess = { id = "tmux 1", tool = { name = "codex" }, conversation = { id = "conv-2" } }
      Session.sessions = function()
        return { mux_sess }
      end
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(1, calls.new)
      assert.are.equal(1, #calls.attach)
      assert.are.equal("new-session", calls.attach[1].id)
    end)

    it("attaches an already attached mux session after capturing its conversation", function()
      local mux_sess = { id = "tmux 1", tool = { name = "codex" } }
      Session._attached = { ["tmux 1"] = mux_sess }
      Session.sessions = function()
        return { mux_sess }
      end
      Resume.capture = function()
        mux_sess.conversation = { id = "conv-1" }
        return mux_sess.conversation
      end
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(0, calls.new)
      assert.are.equal(1, #calls.attach)
      assert.are.equal(mux_sess, calls.attach[1])
    end)

    it("reuses an in-flight resume instead of spawning a duplicate", function()
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(1, calls.new)
      assert.are.equal(2, #calls.attach)
    end)

    it("blocks the duplicate spawn when the provider reports an active writer", function()
      Resume.preflight = function()
        return false, "active_writer"
      end
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.is_false(res.ok)
      assert.is_truthy(res.error:find("active_writer", 1, true))
      assert.are.equal(0, calls.new)
      assert.are.equal(0, #calls.attach)
      assert.are.equal(1, #calls.errors)
      assert.is_truthy(calls.errors[1]:find("active conversation writer", 1, true))
    end)

    it("blocks the duplicate spawn when the writer state is unknown", function()
      Resume.preflight = function()
        return false, "writer_unknown"
      end
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.is_false(res.ok)
      assert.is_truthy(res.error:find("writer_unknown", 1, true))
      assert.are.equal(0, calls.new)
      assert.are.equal(1, #calls.errors)
    end)

    it("opens panel without stealing editor focus by default", function()
      local seen_opts = nil
      State.attach = function(state, opts)
        seen_opts = opts
        calls.attach[#calls.attach + 1] = state.session
        return state
      end
      local res = RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.is_true(res.ok)
      assert.is_table(seen_opts)
      assert.is_true(seen_opts.show)
      assert.is_false(seen_opts.focus)
    end)

    it("spawns when preflight fails for non-blocked reasons", function()
      Resume.preflight = function()
        return false, nil
      end
      RemoteBridge.open_conversation({ tool = "codex", cwd = tmp_dir, conversation_id = "conv-1" })
      assert.are.equal(1, calls.new)
      assert.are.equal(0, #calls.errors)
    end)
  end)
end)
