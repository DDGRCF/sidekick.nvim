---@module 'luassert'

local Resume = require("sidekick.cli.resume")
local WriterLock = require("sidekick.cli.writer_lock")

--- Exact resume commands are flock-wrapped for cross-process writer ownership.
--- Strip the wrap for shape assertions; the wrap itself is tested directly.
local function unwrap(cmd)
  if type(cmd) == "table" and cmd[1] == "flock" then
    return vim.list_slice(cmd, 4)
  end
  return cmd
end

describe("cli conversation resume", function()
  local function tool(config)
    return {
      name = "agent",
      cmd = { "agent", "--ui" },
      config = config,
    }
  end

  it("resumes an exact native conversation id", function()
    local cmd, mode = Resume.command(tool({ resume = { "resume" } }), {
      conversation = { id = "conversation-42", provider = "agent", resumable = true },
    })

    assert.are.same({ "agent", "--ui", "resume", "conversation-42" }, unwrap(cmd))
    assert.are.equal("exact", mode)
  end)

  it("never substitutes the latest conversation for a missing id", function()
    local t = tool({ resume = { "resume" }, continue = { "resume", "--last" } })
    local cmd, mode = Resume.command(t, {})

    assert.is_nil(cmd)
    assert.are.equal("unsupported", mode)
  end)

  it("rejects option-like conversation ids", function()
    local cmd, mode = Resume.command(tool({ resume = { "resume" } }), {
      conversation = { id = "--last", provider = "agent", resumable = true },
    })

    assert.is_nil(cmd)
    assert.are.equal("unsupported", mode)
  end)

  it("never treats an interactive session browser as an exact restore", function()
    local cmd, mode = Resume.command(tool({ resume = { "--resume" } }), {})

    assert.is_nil(cmd)
    assert.are.equal("unsupported", mode)
  end)

  it("reports unsupported tools instead of starting a fresh chat", function()
    local cmd, mode = Resume.command(tool({}), {})

    assert.is_nil(cmd)
    assert.are.equal("unsupported", mode)
  end)

  it("supports provider-owned command adapters", function()
    local cmd, mode = Resume.command(
      tool({
        resume = {
          command = function(_, conversation, saved)
            return { "custom", conversation.id, saved.cwd }
          end,
        },
      }),
      {
        conversation = { id = "abc", provider = "agent", resumable = true },
        cwd = "/tmp/project",
      }
    )

    assert.are.same({ "custom", "abc", "/tmp/project" }, unwrap(cmd))
    assert.are.equal("exact", mode)
  end)

  it("uses exact native ids for Grok Build and OpenCode", function()
    for _, case in ipairs({
      { name = "grok", id = "a1b2c3d4e5f6", args = { "--resume" }, file = "sk/cli/grok.lua" },
      {
        name = "crush",
        id = "019fe6a3-e835-7772-8959-fd1213bf1392",
        args = { "--session" },
        file = "sk/cli/crush.lua",
      },
      {
        name = "opencode",
        id = "ses_1234567890abcdefghijklmnop",
        args = { "--session" },
        file = "sk/cli/opencode.lua",
      },
    }) do
      local config = assert(loadfile(case.file))()
      local cmd, mode = Resume.command({ name = case.name, cmd = config.cmd, config = config }, {
        conversation = { id = case.id, provider = case.name, resumable = true },
      })

      local expected = vim.deepcopy(config.cmd)
      vim.list_extend(expected, { unpack(case.args), case.id })
      assert.are.same(expected, unwrap(cmd))
      assert.are.equal("exact", mode)
    end
  end)

  it("rejects mismatched and explicitly non-resumable conversations", function()
    local t = tool({ resume = { "resume" } })
    assert.is_nil(Resume.command(t, {
      conversation = { id = "abc", provider = "other", resumable = true },
    }))
    assert.is_nil(Resume.command(t, {
      conversation = { id = "abc", provider = "agent", resumable = false },
    }))
  end)

  it("refreshes cached metadata from the currently running conversation", function()
    local Session = require("sidekick.cli.session")
    local old_set = Session.set_conversation
    Session.set_conversation = function(_, conversation)
      return conversation
    end
    local current = Resume.capture({
      tool = tool({
        resume = {
          capture = function()
            return { id = "new", provider = "agent", resumable = true }
          end,
        },
      }),
      conversation = { id = "old", provider = "agent", resumable = true },
      pids = {},
    })
    Session.set_conversation = old_set

    assert.are.equal("new", current.id)
  end)

  it("does not use an unverified cached conversation for an exact capture", function()
    local current = Resume.capture({
      tool = tool({
        capture = function()
          return nil
        end,
      }),
      conversation = { id = "cached", provider = "agent", resumable = true },
      pids = {},
    }, { require_current = true })

    assert.is_nil(current)
  end)

  it("keeps a provider-assigned conversation available before its file exists", function()
    local current = Resume.capture({
      tool = tool({
        capture = function()
          return nil
        end,
      }),
      conversation = {
        id = "managed",
        provider = "agent",
        resumable = true,
        data = { managed = true },
      },
      pids = {},
    }, { require_current = true })

    assert.are.equal("managed", current.id)
  end)

  it("wraps exact commands with the cross-process writer flock", function()
    if not WriterLock.available() then
      return -- flock binary unavailable; nothing to assert on this platform
    end
    local cmd, mode = Resume.command(tool({ resume = { "resume" } }), {
      conversation = { id = "conversation-42", provider = "agent", resumable = true },
    })
    assert.are.equal("exact", mode)
    assert.are.equal("flock", cmd[1])
    assert.are.equal("-n", cmd[2])
    assert.are.equal(WriterLock.path("agent", "conversation-42"), cmd[3])
    assert.are.same({ "agent", "--ui", "resume", "conversation-42" }, vim.list_slice(cmd, 4))
  end)

  it("writer lock status tracks a flock held by another process", function()
    if not WriterLock.available() then
      return -- flock binary unavailable; nothing to assert on this platform
    end
    local conv = { id = "conv-lock-test", provider = "agent", resumable = true }
    assert.are.equal("free", WriterLock.conversation_status(conv, "agent"))
    local path = WriterLock.path("agent", "conv-lock-test")
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    -- Hold the lock in a child process exactly like a wrapped agent would.
    local proc = vim.system({ "flock", "-n", path, "sleep", "10" })
    local deadline = vim.uv.now() + 2000
    local seen = "free"
    while vim.uv.now() < deadline do
      seen = WriterLock.conversation_status(conv, "agent")
      if seen == "active" then
        break
      end
      vim.wait(20)
    end
    if proc and proc.pid then
      pcall(vim.uv.kill, proc.pid, 15)
    end
    os.remove(path)
    assert.are.equal("active", seen)
  end)

  it("preflight blocks a resume whose writer lock is held", function()
    if not WriterLock.available() then
      return -- flock binary unavailable; nothing to assert on this platform
    end
    local conv = { id = "conv-preflight-test", provider = "agent", resumable = true }
    local path = WriterLock.path("agent", conv.id)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local proc = vim.system({ "flock", "-n", path, "sleep", "10" })
    local ready, reason
    local deadline = vim.uv.now() + 2000
    while vim.uv.now() < deadline do
      if WriterLock.conversation_status(conv, "agent") == "active" then
        break
      end
      vim.wait(20)
    end
    ready, reason = Resume.preflight(tool({}), { conversation = conv })
    if proc and proc.pid then
      pcall(vim.uv.kill, proc.pid, 15)
    end
    os.remove(path)
    assert.is_false(ready)
    assert.are.equal("active_writer", reason)
  end)
end)
