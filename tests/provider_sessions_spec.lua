---@module 'luassert'

local Provider = require("sidekick.cli.provider_sessions")

describe("cli provider sessions", function()
  it("uses one start time across synchronous OpenCode verification polls", function()
    local verify, poll, now = Provider.verify, Provider.verify_poll, vim.uv.now
    local calls = 0
    Provider.verify = function()
      return true
    end
    vim.uv.now = function()
      calls = calls + 1
      return calls * 600
    end
    Provider.verify_poll = function(_, _, _, _, step)
      step()
      step()
      return true
    end
    local terminal = { tool = {}, cwd = "/tmp", pids = {}, is_running = function() return true end }
    local ok, result = pcall(Provider.adapter("opencode", {}).verify, {}, terminal, { id = "session" })
    Provider.verify, Provider.verify_poll, vim.uv.now = verify, poll, now
    assert.is_true(ok)
    assert.is_true(result)
    assert.are.equal(3, calls)
  end)

  local function sqlite(path, marker, ids)
    local file = assert(io.open(path, "wb"))
    file:write("SQLite format 3\0", string.rep("\0", 84), "CREATE TABLE ", marker, " ", table.concat(ids, " "))
    file:flush()
    return file
  end

  local function buffer(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    return buf
  end

  it("captures and verifies an open Codex session file by process identity", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local path = root .. "/rollout-conversation.jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ type = "session_meta", payload = { id = "conversation-42" } }) .. "\n")
    file:flush()
    local old_root = Provider.roots.codex
    Provider.roots.codex = vim.fs.normalize(root)

    local conversation = Provider.capture("codex", { pids = { vim.fn.getpid() } })

    assert.are.equal("conversation-42", conversation.id)
    assert.are.equal("codex", conversation.provider)
    assert.is_true(Provider.verify("codex", conversation))
    file:close()
    Provider.roots.codex = old_root
    vim.fn.delete(root, "rf")
  end)

  it("uses CODEX_HOME from the Codex tool environment", function()
    local home = vim.fn.tempname()
    local root = home .. "/sessions"
    vim.fn.mkdir(root, "p")
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd4"
    local path = root .. "/rollout-conversation.jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ type = "session_meta", payload = { id = id } }) .. "\n")
    file:flush()

    local conversation = Provider.capture("codex", {
      pids = { vim.fn.getpid() },
      cwd = home,
      tool = { env = { CODEX_HOME = home } },
    })

    assert.are.equal(id, conversation.id)
    assert.is_true(Provider.verify("codex", conversation, { env = { CODEX_HOME = home } }, home))
    file:close()
    vim.fn.delete(home, "rf")
  end)

  it("uses CODEX_HOME from the configured tool environment", function()
    local home = vim.fn.tempname()
    local root = home .. "/sessions"
    vim.fn.mkdir(root, "p")
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd5"
    local path = root .. "/rollout-conversation.jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ type = "session_meta", payload = { id = id } }) .. "\n")
    file:flush()

    local tool = { config = { env = { CODEX_HOME = home } } }
    local conversation = Provider.capture("codex", {
      pids = { vim.fn.getpid() },
      cwd = home,
      tool = tool,
    })

    assert.are.equal(id, conversation.id)
    assert.is_true(Provider.verify("codex", conversation, tool, home))
    file:close()
    vim.fn.delete(home, "rf")
  end)

  it("reads Codex session metadata larger than the prefix buffer", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd4"
    local path = root .. "/rollout-conversation.jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({
      type = "session_meta",
      payload = { id = id, instructions = string.rep("x", 128 * 1024) },
    }) .. "\n")
    file:flush()
    local old_root = Provider.roots.codex
    Provider.roots.codex = vim.fs.normalize(root)

    local conversation = Provider.capture("codex", { pids = { vim.fn.getpid() } })

    assert.are.equal(id, conversation.id)
    file:close()
    Provider.roots.codex = old_root
    vim.fn.delete(root, "rf")
  end)

  it("locates and verifies a Codex session file when path metadata was omitted", function()
    local root = vim.fn.tempname()
    local sub = root .. "/2026/09"
    vim.fn.mkdir(sub, "p")
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd9"
    local path = sub .. "/rollout-2026-09-18T00-00-00-" .. id .. ".jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ type = "session_meta", payload = { id = id } }) .. "\n")
    file:close()
    local old_root = Provider.roots.codex
    Provider.roots.codex = vim.fs.normalize(root)

    local conversation = { id = id, provider = "codex", resumable = true }
    local verified = Provider.verify("codex", conversation)

    Provider.roots.codex = old_root
    vim.fn.delete(root, "rf")
    assert.is_true(verified)
    assert.are.equal(vim.fs.normalize(path), conversation.data.path)
  end)

  it("captures and verifies an open Claude session file", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd4"
    local path = root .. "/-tmp-project/" .. id .. ".jsonl"
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ sessionId = id }) .. "\n")
    file:flush()
    local old_root = Provider.roots.claude
    Provider.roots.claude = vim.fs.normalize(root)

    local conversation = Provider.capture("claude", { pids = { vim.fn.getpid() } })

    assert.are.equal(id, conversation.id)
    assert.are.equal("claude", conversation.provider)
    assert.is_true(Provider.verify("claude", conversation))
    local without_path = { id = id, provider = "claude", resumable = true }
    assert.is_true(Provider.verify("claude", without_path))
    assert.are.equal(path, without_path.data.path)
    file:close()
    Provider.roots.claude = old_root
    vim.fn.delete(root, "rf")
  end)

  it("captures an explicit Claude session id before its transcript is open", function()
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd7"
    local conversation = Provider.capture("claude", {
      tool = { cmd = { "claude", "--session-id", id } },
      pids = {},
    })

    assert.are.equal(id, conversation.id)
    assert.are.equal("claude", conversation.provider)
    assert.is_true(conversation.resumable)
    assert.is_true(Provider.verify("claude", conversation))
  end)

  it("ignores session ids from non-Claude descendant processes", function()
    local Procs = require("sidekick.cli.procs")
    local old_new, old_pids = Procs.new, Procs.pids
    local claude_id = "019fd4cb-881f-74a2-bb84-571584e30dd8"
    local processes = {
      [101] = { cmd = "claude --session-id " .. claude_id },
      [102] = { cmd = "helper --session-id 019fd4cb-881f-74a2-bb84-571584e30dd9" },
    }
    Procs.new = function()
      return {
        get = function(_, pid)
          return processes[pid]
        end,
      }
    end
    Procs.pids = function()
      return { 101, 102 }
    end

    local conversation = Provider.capture("claude", {
      tool = {
        cmd = { "claude" },
        is_proc = function(_, proc)
          return proc.cmd:match("^claude%s") ~= nil
        end,
      },
      pids = { 101 },
    })

    Procs.new, Procs.pids = old_new, old_pids
    assert.are.equal(claude_id, conversation.id)
  end)

  it("does not guess between multiple Claude session files", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local first = "019fd4cb-881f-74a2-bb84-571584e30dd5"
    local second = "019fd4cb-881f-74a2-bb84-571584e30dd6"
    local first_path = root .. "/-tmp-project/" .. first .. ".jsonl"
    local second_path = root .. "/-tmp-project/" .. second .. ".jsonl"
    vim.fn.mkdir(vim.fs.dirname(first_path), "p")
    local first_file = assert(io.open(first_path, "wb"))
    first_file:write(vim.json.encode({ sessionId = first }) .. "\n")
    first_file:flush()
    local second_file = assert(io.open(second_path, "wb"))
    second_file:write(vim.json.encode({ sessionId = second }) .. "\n")
    second_file:flush()
    local old_root = Provider.roots.claude
    Provider.roots.claude = vim.fs.normalize(root)

    local conversation = Provider.capture("claude", { pids = { vim.fn.getpid() } })

    assert.is_nil(conversation)
    first_file:close()
    second_file:close()
    Provider.roots.claude = old_root
    vim.fn.delete(root, "rf")
  end)

  it("ignores the parent file while capturing a forked Claude session", function()
    local root = vim.fn.tempname()
    local project = root .. "/-tmp-project"
    vim.fn.mkdir(project, "p")
    local parent = "019fd4cb-881f-74a2-bb84-571584e30dd5"
    local child = "019fd4cb-881f-74a2-bb84-571584e30dd6"
    local parent_file = assert(io.open(project .. "/" .. parent .. ".jsonl", "wb"))
    parent_file:write(vim.json.encode({ sessionId = parent }) .. "\n")
    parent_file:flush()
    local child_file = assert(io.open(project .. "/" .. child .. ".jsonl", "wb"))
    child_file:write(vim.json.encode({ sessionId = child }) .. "\n")
    child_file:flush()
    local old_root = Provider.roots.claude
    Provider.roots.claude = vim.fs.normalize(root)

    local conversation = Provider.capture("claude", {
      pids = { vim.fn.getpid() },
      forked_from = { provider = "claude", id = parent },
      tool = { cmd = { "claude", "--fork-session" } },
    })

    assert.are.equal(child, conversation.id)
    parent_file:close()
    child_file:close()
    Provider.roots.claude = old_root
    vim.fn.delete(root, "rf")
  end)

  it("blocks Codex resume while another process holds the thread writer lock", function()
    local home = vim.fn.tempname()
    local locks = home .. "/thread-writer-locks"
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd6"
    vim.fn.mkdir(locks, "p")
    local lock = assert(io.open(locks .. "/" .. id .. ".lock", "w"))
    lock:close()

    local old_system = vim.system
    local old_executable = vim.fn.executable
    local command
    vim.system = function(cmd)
      command = cmd
      return {
        wait = function()
          return { code = 1 }
        end,
      }
    end
    vim.fn.executable = function(name)
      return name == "flock" and 1 or old_executable(name)
    end

    local tool = { env = { CODEX_HOME = home } }
    local adapter = Provider.adapter("codex", { "resume" })
    local ok, reason = adapter.preflight(tool, { id = id }, { cwd = home })

    vim.system = old_system
    vim.fn.executable = old_executable
    vim.fn.delete(home, "rf")
    assert.is_false(ok)
    assert.are.equal("active_writer", reason)
    assert.are.same({ "flock", "-n", locks .. "/" .. id .. ".lock", "-c", "true" }, command)
  end)

  it("does not treat a stale Codex writer lock file as active", function()
    local home = vim.fn.tempname()
    local locks = home .. "/thread-writer-locks"
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd7"
    vim.fn.mkdir(locks, "p")
    local lock = assert(io.open(locks .. "/" .. id .. ".lock", "w"))
    lock:close()

    local old_system = vim.system
    local old_executable = vim.fn.executable
    vim.system = function()
      return {
        wait = function()
          return { code = 0 }
        end,
      }
    end
    vim.fn.executable = function(name)
      return name == "flock" and 1 or old_executable(name)
    end
    local status = Provider.codex_writer_status(id, { env = { CODEX_HOME = home } }, home)
    vim.system = old_system
    vim.fn.executable = old_executable
    vim.fn.delete(home, "rf")

    assert.are.equal("free", status)
  end)

  it("reports a Codex active-writer bootstrap failure to workspace restore", function()
    local home = vim.fn.tempname()
    local root = home .. "/sessions"
    local id = "019fd4cb-881f-74a2-bb84-571584e30dd8"
    local path = root .. "/rollout.jsonl"
    vim.fn.mkdir(root, "p")
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ type = "session_meta", payload = { id = id } }) .. "\n")
    file:flush()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "thread/resume failed: already has an active writer" })

    local terminal = {
      buf = buf,
      cwd = home,
      closed = false,
      tool = { env = { CODEX_HOME = home } },
      is_running = function()
        return true
      end,
    }
    local adapter = Provider.adapter("codex", { "resume" })
    local ok, reason = adapter.verify(terminal.tool, terminal, { id = id, data = { path = path } })

    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    vim.fn.delete(home, "rf")
    assert.is_false(ok)
    assert.are.equal("active_writer", reason)
  end)

  it("captures and verifies an open Antigravity conversation database", function()
    local state_root = vim.fn.tempname()
    local root = state_root .. "/conversations"
    vim.fn.mkdir(root, "p")
    local id = "b98bb537-9e1f-4780-8fb4-2f4f0a3b9712"
    local path = root .. "/" .. id .. ".db"
    vim.fn.mkdir(state_root .. "/cache", "p")
    local metadata = assert(io.open(state_root .. "/cache/conversation_metadata.json", "wb"))
    metadata:write(vim.json.encode({ conversations = { [id] = { summary = { ProjectID = "project-42" } } } }))
    metadata:flush()
    local file = assert(io.open(path, "wb"))
    file:write("not a database")
    file:flush()
    local old_root = Provider.roots.antigravity
    Provider.roots.antigravity = vim.fs.normalize(root)

    local invalid = {
      id = id,
      provider = "antigravity",
      resumable = true,
      data = { path = path },
    }
    assert.is_false(Provider.verify("antigravity", invalid))

    file:seek("set", 0)
    file:write("SQLite format 3\0", string.rep("\0", 84), "CREATE TABLE trajectory_meta")
    file:flush()
    local conversation = Provider.capture("antigravity", { pids = { vim.fn.getpid() } })

    assert.are.equal(id, conversation.id)
    assert.are.equal("antigravity", conversation.provider)
    assert.are.equal("project-42", conversation.data.project_id)
    assert.is_true(Provider.verify("antigravity", conversation))

    file:close()
    metadata:close()
    Provider.roots.antigravity = old_root
    vim.fn.delete(state_root, "rf")
  end)

  it("captures Antigravity's current conversation from its open CLI log", function()
    local state_root = vim.fn.tempname()
    local root = state_root .. "/conversations"
    local log_root = state_root .. "/log"
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(log_root, "p")
    local parent = "b98bb537-9e1f-4780-8fb4-2f4f0a3b9712"
    local child = "d01a6fc4-1693-44c0-942b-f593f591c236"
    local parent_file = sqlite(root .. "/" .. parent .. ".db", "trajectory_meta", {})
    parent_file:close()
    local child_file = sqlite(root .. "/" .. child .. ".db", "trajectory_meta", {})
    child_file:close()
    local log = assert(io.open(log_root .. "/cli-20260819_001545.log", "wb"))
    log:write("Streaming conversation " .. parent .. "\n")
    log:write("Streaming conversation " .. child .. "\n")
    log:flush()
    local old_root = Provider.roots.antigravity
    Provider.roots.antigravity = vim.fs.normalize(root)

    local conversation = Provider.capture("antigravity", { pids = { vim.fn.getpid() } })

    assert.are.equal(child, conversation.id)
    assert.are.equal(root .. "/" .. child .. ".db", conversation.data.path)
    log:close()
    Provider.roots.antigravity = old_root
    vim.fn.delete(state_root, "rf")
  end)

  it("captures and verifies the Grok session id rendered by its process", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "a1b2c3d4e5f6"
    local path = root .. "/grok.db"
    local file = sqlite(path, "sessions", { id })
    local buf = buffer({ "Grok Code", id })
    local old_root = Provider.roots.grok
    Provider.roots.grok = vim.fs.normalize(root)

    local conversation = Provider.capture("grok", {
      pids = { vim.fn.getpid() },
      buf = buf,
      tool = { cmd = { "grok" } },
    })

    assert.are.equal(id, conversation.id)
    assert.are.equal("grok", conversation.provider)
    assert.is_true(Provider.verify("grok", conversation))

    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    Provider.roots.grok = old_root
    vim.fn.delete(root, "rf")
  end)

  it("ignores the parent id while capturing a forked Grok session", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local parent = "a1b2c3d4e5f6"
    local child = "b2c3d4e5f6a7"
    local path = root .. "/grok.db"
    local file = sqlite(path, "sessions", { parent, child })
    local buf = buffer({ "Grok Code", parent, child })
    local old_root = Provider.roots.grok
    Provider.roots.grok = vim.fs.normalize(root)

    local conversation = Provider.capture("grok", {
      pids = { vim.fn.getpid() },
      buf = buf,
      forked_from = { provider = "grok", id = parent },
      tool = { cmd = { "grok", "--fork-session" } },
    })

    assert.are.equal(child, conversation.id)
    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    Provider.roots.grok = old_root
    vim.fn.delete(root, "rf")
  end)

  it("captures UUID-shaped Grok session ids from newer clients", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "019fe6a3-e835-7772-8959-fd1213bf1391"
    local path = root .. "/grok.db"
    local file = sqlite(path, "sessions", { id })
    local buf = buffer({ "Grok Code", "Session ID: " .. id })
    local old_root = Provider.roots.grok
    Provider.roots.grok = vim.fs.normalize(root)

    local conversation = Provider.capture("grok", {
      pids = { vim.fn.getpid() },
      buf = buf,
      tool = { cmd = { "grok" } },
    })

    assert.are.equal(id, conversation.id)
    assert.is_true(Provider.verify("grok", conversation))

    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    Provider.roots.grok = old_root
    vim.fn.delete(root, "rf")
  end)

  it("captures Grok Build sessions from their UUID directory", function()
    local root = vim.fn.tempname()
    local id = "019fe6a3-e835-7772-8959-fd1213bf1391"
    local path = root .. "/sessions/%2Ftmp%2Fproject/" .. id .. "/updates.jsonl"
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local file = assert(io.open(path, "wb"))
    file:write("{}\n")
    file:flush()
    local buf = buffer({ "Grok Build", "Session ID: " .. id })
    local old_root = Provider.roots.grok
    Provider.roots.grok = vim.fs.normalize(root)

    local conversation = Provider.capture("grok", {
      pids = { vim.fn.getpid() },
      buf = buf,
      cwd = "/tmp/project",
      tool = { cmd = { "grok" } },
    })

    assert.are.equal(id, conversation.id)
    assert.is_true(Provider.verify("grok", conversation))

    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    Provider.roots.grok = old_root
    vim.fn.delete(root, "rf")
  end)

  it("captures a Cursor chat store opened by the running agent", function()
    local root = vim.fn.tempname()
    local workspace = root .. "/workspace"
    local id = "019fe6a3-e835-7772-8959-fd1213bf1392"
    local path = workspace .. "/" .. id .. "/store.db"
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local file = sqlite(path, "messages", { id })
    local old_root = Provider.roots.cursor
    Provider.roots.cursor = vim.fs.normalize(root)

    local conversation = Provider.capture("cursor", {
      pids = { vim.fn.getpid() },
      tool = { cmd = { "cursor-agent" } },
    })

    assert.are.equal(id, conversation.id)
    assert.are.equal("cursor", conversation.provider)
    assert.is_true(Provider.verify("cursor", conversation))

    file:close()
    Provider.roots.cursor = old_root
    vim.fn.delete(root, "rf")
  end)

  it("captures and verifies an open Crush session database", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "019fe6a3-e835-7772-8959-fd1213bf1392"
    local path = root .. "/crush.db"
    local file = sqlite(path, "sessions", { id })
    local cli = assert(io.open(root .. "/crush", "wb"))
    cli:write('#!/bin/sh\nprintf \'%s\\n\' \'[{"id":"abcdef1234567890","uuid":"', id, '","title":"Review"}]\'\n')
    cli:close()
    vim.fn.setfperm(root .. "/crush", "rwx------")
    local old_path = vim.env.PATH
    vim.env.PATH = root .. ":" .. old_path
    local old_root = Provider.roots.crush
    Provider.roots.crush = vim.fs.normalize(root)

    local conversation = Provider.capture("crush", {
      pids = { vim.fn.getpid() },
      tool = { cmd = { "crush" } },
    })

    assert.are.equal(id, conversation.id)
    assert.are.equal("crush", conversation.provider)
    assert.are.equal(vim.fs.normalize(path), conversation.data.path)
    assert.is_true(Provider.verify("crush", conversation))

    file:close()
    vim.env.PATH = old_path
    Provider.roots.crush = old_root
    vim.fn.delete(root, "rf")
  end)

  it("does not guess between multiple Crush sessions in one database", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local first = "019fe6a3-e835-7772-8959-fd1213bf1392"
    local second = "019fe6a3-e835-7772-8959-fd1213bf1393"
    local path = root .. "/crush.db"
    local file = sqlite(path, "sessions", { first, second })
    local cli = assert(io.open(root .. "/crush", "wb"))
    cli:write(
      '#!/bin/sh\nprintf \'%s\\n\' \'[{"id":"abcdef1234567890","uuid":"',
      first,
      '"},{"id":"1234567890abcdef","uuid":"',
      second,
      "\"}]'\n"
    )
    cli:close()
    vim.fn.setfperm(root .. "/crush", "rwx------")
    local old_path = vim.env.PATH
    vim.env.PATH = root .. ":" .. old_path
    local old_root = Provider.roots.crush
    Provider.roots.crush = vim.fs.normalize(root)

    local conversation = Provider.capture("crush", {
      pids = { vim.fn.getpid() },
      tool = { cmd = { "crush" } },
    })

    assert.is_nil(conversation)

    file:close()
    vim.env.PATH = old_path
    Provider.roots.crush = old_root
    vim.fn.delete(root, "rf")
  end)

  it("discovers Crush data_directory from project configuration", function()
    local project = vim.fn.tempname()
    local data_dir = project .. "/custom-data"
    local bin = project .. "/bin"
    vim.fn.mkdir(data_dir, "p")
    vim.fn.mkdir(bin, "p")
    local config = assert(io.open(project .. "/crush.json", "wb"))
    config:write(vim.json.encode({ options = { data_directory = "custom-data" } }))
    config:close()

    local id = "019fe6a3-e835-7772-8959-fd1213bf1394"
    local path = data_dir .. "/crush.db"
    local file = sqlite(path, "sessions", { id })
    local cli = assert(io.open(bin .. "/crush", "wb"))
    cli:write('#!/bin/sh\nprintf \'%s\\n\' \'[{"id":"abcdef1234567890","uuid":"', id, "\"}]'\n")
    cli:close()
    vim.fn.setfperm(bin .. "/crush", "rwx------")
    local old_path = vim.env.PATH
    vim.env.PATH = bin .. ":" .. old_path
    local old_root = Provider.roots.crush
    Provider.roots.crush = vim.fs.normalize(project .. "/other-data")
    local tool = { cmd = { "crush" } }

    local conversation = Provider.capture("crush", {
      pids = { vim.fn.getpid() },
      cwd = project,
      tool = tool,
    })

    assert.are.equal(id, conversation.id)
    assert.are.equal(vim.fs.normalize(path), conversation.data.path)
    assert.is_true(Provider.verify("crush", conversation, tool, project))

    file:close()
    vim.env.PATH = old_path
    Provider.roots.crush = old_root
    vim.fn.delete(project, "rf")
  end)

  it("captures and structurally verifies an OpenCode session id", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "ses_abcdef1234567890ABCDEFGHIJ"
    local path = root .. "/opencode.db"
    local file = sqlite(path, "session", { id })
    local cli = assert(io.open(root .. "/opencode", "wb"))
    cli:write("#!/bin/sh\nprintf '%s\\n' '[{\"id\":\"", id, "\"}]'\n")
    cli:close()
    vim.fn.setfperm(root .. "/opencode", "rwx------")
    local old_path = vim.env.PATH
    vim.env.PATH = root .. ":" .. old_path
    local old_root = Provider.roots.opencode
    Provider.roots.opencode = vim.fs.normalize(root)
    local Session = require("sidekick.cli.session")
    local old_backend = Session.backends.opencode
    Session.backends.opencode = {
      sessions = function()
        return {}
      end,
    }
    local session = {
      pids = { vim.fn.getpid() },
      buf = buffer({ id }),
      tool = { cmd = { "opencode" } },
    }

    local conversation = Provider.capture("opencode", session)

    assert.are.equal(id, conversation.id)
    assert.are.equal("opencode", conversation.provider)
    assert.is_true(Provider.verify("opencode", conversation))

    Session.backends.opencode = old_backend
    vim.api.nvim_buf_delete(session.buf, { force = true })
    file:close()
    vim.env.PATH = old_path
    Provider.roots.opencode = old_root
    vim.fn.delete(root, "rf")
  end)

  it("binds an active OpenCode id to that process server", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "ses_abcdef1234567890ABCDEFGHIJ"
    local curl = assert(io.open(root .. "/curl", "wb"))
    curl:write("#!/bin/sh\nprintf '%s\\n' '{\"", id, '":{"type":"busy"}}\'\n')
    curl:close()
    vim.fn.setfperm(root .. "/curl", "rwx------")
    local old_path = vim.env.PATH
    vim.env.PATH = root .. ":" .. old_path
    local Session = require("sidekick.cli.session")
    local old_backend = Session.backends.opencode
    Session.backends.opencode = {
      sessions = function()
        return {
          {
            pid = vim.fn.getpid(),
            pids = { vim.fn.getpid() },
            base_url = "http://127.0.0.1:12345",
          },
        }
      end,
    }

    local conversation = Provider.capture("opencode", { pids = { vim.fn.getpid() } })

    assert.are.equal(id, conversation.id)
    assert.are.equal("opencode", conversation.provider)
    Session.backends.opencode = old_backend
    vim.env.PATH = old_path
    vim.fn.delete(root, "rf")
  end)

  it("rejects ambiguous OpenCode ids instead of guessing", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local first = "ses_1234567890abcdefghijklmnop"
    local second = "ses_abcdef1234567890ABCDEFGHIJ"
    local path = root .. "/opencode-beta.db"
    local file = sqlite(path, "session", { first, second })
    local buf = buffer({ first, second })
    local old_root = Provider.roots.opencode
    Provider.roots.opencode = vim.fs.normalize(root)
    local Session = require("sidekick.cli.session")
    local old_backend = Session.backends.opencode
    Session.backends.opencode = {
      sessions = function()
        return {}
      end,
    }

    local conversation = Provider.capture("opencode", {
      pids = { vim.fn.getpid() },
      buf = buf,
      tool = { cmd = { "opencode" } },
    })

    assert.is_nil(conversation)
    Session.backends.opencode = old_backend
    vim.api.nvim_buf_delete(buf, { force = true })
    file:close()
    Provider.roots.opencode = old_root
    vim.fn.delete(root, "rf")
  end)

  it("resolves Antigravity database path from conversation id when data.path is missing", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local id = "ag-conv-1234"
    local path = root .. "/" .. id .. ".db"
    local file = sqlite(path, "trajectory_meta", { "CREATE TABLE trajectory_meta(id TEXT);" })
    file:close()
    local old_root = Provider.roots.antigravity
    Provider.roots.antigravity = vim.fs.normalize(root)

    local conversation = { id = id, provider = "antigravity", resumable = true }
    local ok = Provider.verify("antigravity", conversation)

    Provider.roots.antigravity = old_root
    vim.fn.delete(root, "rf")
    assert.is_true(ok)
    assert.are.equal(vim.fs.normalize(path), conversation.data.path)
  end)
end)
