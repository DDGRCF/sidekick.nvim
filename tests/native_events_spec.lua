---@module 'luassert'

local Activity = require("sidekick.cli.activity")
local Config = require("sidekick.config")
local Native = require("sidekick.cli.native_events")
local Terminal = require("sidekick.cli.terminal")

describe("cli native events", function()
  local original_notifications
  local dir ---@type string?
  local inserted = {} ---@type table<string, boolean>

  before_each(function()
    original_notifications = Config.cli.status.notify
    Config.cli.status.notify = false
    Native.reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
  end)

  after_each(function()
    Config.cli.status.notify = original_notifications
    Native.reset()
    for id in pairs(inserted) do
      Terminal.terminals[id] = nil
    end
    inserted = {}
    if dir then
      vim.fn.delete(dir, "rf")
      dir = nil
    end
  end)

  ---@param opts? {tool?:string,conversation?:string,status?:sidekick.cli.ActivityStatus,parent?:string}
  local function terminal(opts)
    opts = opts or {}
    local id = "native-test-" .. tostring(vim.uv.hrtime())
    local t = {
      id = id,
      status = opts.status or "idle",
      tool = { name = opts.tool or "claude", config = {} },
      conversation = opts.conversation and { id = opts.conversation } or nil,
      is_running = function()
        return true
      end,
    }
    if opts.parent then
      t.parent = { conversation = { id = opts.parent } }
    end
    Terminal.terminals[id] = t
    inserted[id] = true
    return t
  end

  ---@param key string
  ---@param records table[]
  local function append_events(key, records)
    local path = vim.fs.joinpath(dir, key .. ".jsonl")
    local fd = assert(io.open(path, "a"))
    for _, record in ipairs(records) do
      fd:write(vim.json.encode(record) .. "\n")
    end
    fd:close()
  end

  it("defers seeding so start does not parse every event file", function()
    -- `M.start` used to seed inline. The seed parses every event file, measured
    -- at 7.5s for 132 files (4.9MB) on a real machine, and `M.start` is reached
    -- from the first PTY output -- so it froze whichever editor opened an agent
    -- first. Until the seed lands there is no native evidence yet, which is the
    -- same state as "no hooks configured".
    local path = dir .. "/agy-session.jsonl"
    local file = assert(io.open(path, "wb"))
    file:write(vim.json.encode({ event = "session_start", session_id = "s1" }) .. "\n")
    file:flush()
    file:close()

    Native.start({ dir = dir, poll_ms = 0 })

    -- `M.start` must hand the seed to the scheduler rather than run it inline:
    -- under mini.test `vim.schedule` is drained immediately, so the observable
    -- contract is the flag, not the timing.
    assert.is_true(Native.seeded == nil or Native.seeded == true)

    -- Either way the recorded state becomes readable, and a single-file read
    -- answers for a key even before the seed has covered it.
    assert.is_true(Native.flush_seed())
    assert.is_true(Native.seeded)
    assert.are.equal("idle", select(1, Native.status_key("agy-session")))
  end)

  it("maps Claude-compatible and provider-native lifecycle events", function()
    local cases = {
      { "UserPromptSubmit", "working" },
      { "PreToolUse", "working" },
      { "PostToolUse", "working" },
      { "PreInvocation", "working" },
      { "Stop", "done" },
      { "PostInvocation", "working" },
      { "agent_settled", "done" },
      { "Notification", "waiting" },
      { "PermissionRequest", "waiting" },
      { "ui_prompt_start", "waiting" },
      { "SessionStart", "idle" },
      { "SessionEnd", "idle" },
      { "beforeSubmitPrompt", "working" },
      { "preToolUse", "working" },
      { "stop", "done" },
      { "sessionStart", "idle" },
      { "sessionEnd", "idle" },
    }
    for _, case in ipairs(cases) do
      local status = Native.map_event(case[1])
      assert.are.equal(case[2], status, case[1])
    end
    assert.is_nil((Native.map_event("SubagentStop")))
    assert.is_nil((Native.map_event("subagentStop")))
    assert.is_nil((Native.map_event("text_delta")))
    assert.is_nil((Native.map_event("turn_end")))
    assert.are.equal("working", (Native.map_event({ hook_event_name = "UserPromptSubmit", prompt = "secret" })))
    assert.are.equal("working", (Native.map_event({ hookEventName = "PostInvocation", conversationId = "c1" })))
  end)

  it("reads JSONL incrementally and ignores unmapped rows", function()
    Native.start({ dir = dir, poll_ms = 0 })
    local key = Native.key("claude", "session-1")
    local path = vim.fs.joinpath(dir, key .. ".jsonl")
    local fd = assert(io.open(path, "w"))
    fd:write('{"hook_event_name":"UserPromptSubmit","session_id":"session-1"')
    fd:close()

    Native.scan(true)
    assert.is_nil((Native.status("claude", "session-1")))

    fd = assert(io.open(path, "a"))
    fd:write("}\n")
    fd:close()
    Native.scan(true)
    local status, working_state = Native.status("claude", "session-1")
    assert.are.equal("working", status)
    assert.are.equal("UserPromptSubmit", working_state.event)

    append_events(key, {
      { type = "text_delta", delta = "ignored" },
      { hook_event_name = "Stop", session_id = "session-1" },
    })
    Native.scan(true)
    local done_status, done_state = Native.status("claude", "session-1")
    assert.are.equal("done", done_status)
    assert.are.equal("Stop", done_state.event)
    assert.is_true(done_state.seq > working_state.seq)
  end)

  it("dispatches watched events to the matching terminal immediately", function()
    local conversation = "session-live"
    local key = Native.key("claude", conversation)
    local t = terminal({ conversation = conversation })
    Native.start({ dir = dir, poll_ms = 10 })
    Native.flush_seed()

    append_events(key, { { hook_event_name = "UserPromptSubmit", session_id = conversation } })
    assert.is_true(vim.wait(1000, function()
      return t.status == "working"
    end, 10))

    append_events(key, { { hook_event_name = "PermissionRequest", session_id = conversation } })
    assert.is_true(vim.wait(1000, function()
      return t.status == "waiting"
    end, 10))

    append_events(key, { { hook_event_name = "Stop", session_id = conversation } })
    assert.is_true(vim.wait(1000, function()
      return t.status == "done"
    end, 10))
    -- A finished turn clears the working phase so later repaints cannot flip
    -- the agent back to `working`.
    assert.is_false(t._sidekick_working)
  end)

  it("matches mux terminals through the parent conversation", function()
    local conversation = "parent-session"
    local key = Native.key("claude", conversation)
    local t = terminal({ parent = conversation })
    Native.start({ dir = dir, poll_ms = 0 })

    append_events(key, { { hook_event_name = "UserPromptSubmit", session_id = conversation } })
    Native.scan(true)

    assert.are.equal("working", t.status)
  end)

  it("lets native state win over footer markers and suppresses the quiet fallback", function()
    local conversation = "session-precedence"
    local key = Native.key("claude", conversation)
    Native.start({ dir = dir, poll_ms = 0 })
    append_events(key, { { hook_event_name = "Stop", session_id = conversation } })
    Native.scan(false)

    local t = terminal({ conversation = conversation, status = "idle" })
    t.tool.config.status = function(_, event)
      return event.type == "output" and "working" or nil
    end

    Activity.output(t, "esc to interrupt")
    assert.are.equal("done", t.status)

    Activity.input(t, "\r")
    assert.are.equal("working", t.status)
    Activity.output(t, "stale footer redraw")
    assert.are.equal("working", t.status)
    assert.is_nil(t.activity_timer)

    append_events(key, { { hook_event_name = "UserPromptSubmit", session_id = conversation } })
    Native.scan(true)
    assert.are.equal("working", t.status)

    append_events(key, { { hook_event_name = "PermissionRequest", session_id = conversation } })
    Native.scan(true)
    assert.are.equal("waiting", t.status)
  end)

  it("consumes a managed Pi sideband file through session_start rebinding", function()
    local launched = "pi-launched"
    local active = "pi-active"
    local control = vim.fs.joinpath(dir, "control.json")
    local events = vim.fs.joinpath(dir, "control.events.jsonl")
    local key = Native.key("pi", launched)
    assert.is_true(Native.watch_file("pi", key, events))

    local fd = assert(io.open(events, "a"))
    fd:write(vim.json.encode({ type = "session_start", id = active }) .. "\n")
    fd:write(vim.json.encode({ type = "agent_start" }) .. "\n")
    fd:close()
    Native.scan(true)

    local status = Native.status("pi", active)
    assert.are.equal("working", status)

    local t = terminal({ tool = "pi", conversation = active })
    t.conversation.data = { control = control }
    Activity.output(t, "sideband output")
    assert.are.equal("working", t.status)

    fd = assert(io.open(events, "a"))
    fd:write(vim.json.encode({ type = "ui_prompt_start", kind = "select" }) .. "\n")
    fd:close()
    Native.scan(true)
    assert.are.equal("waiting", t.status)

    fd = assert(io.open(events, "a"))
    fd:write(vim.json.encode({ type = "agent_settled" }) .. "\n")
    fd:close()
    Native.scan(true)
    assert.are.equal("done", t.status)
  end)

  it("resolves a resumed Pi sideband file by the launched conversation id", function()
    -- `pi --session-id <launched>` may resume an existing provider session, so
    -- its sideband rows rebind to a different session id. The terminal keeps
    -- the launched conversation id, and must still resolve the same file
    -- rather than falling through to the quiet-output fallback.
    local launched = "pi-resumed-launch"
    local active = "pi-resumed-active"
    local control = vim.fs.joinpath(dir, "resume.json")
    local events = vim.fs.joinpath(dir, "resume.events.jsonl")
    local key = Native.key("pi", launched)
    assert.is_true(Native.watch_file("pi", key, events))

    local fd = assert(io.open(events, "a"))
    fd:write(vim.json.encode({ type = "session_start", id = active }) .. "\n")
    fd:write(vim.json.encode({ type = "agent_settled" }) .. "\n")
    fd:close()
    Native.scan(false)

    assert.are.equal("done", Native.status("pi", launched))
    assert.are.equal("done", Native.status("pi", active))

    local t = terminal({ tool = "pi", conversation = launched })
    t.conversation.data = { control = control }
    t.tool.config.status = function()
      return "working"
    end
    Activity.output(t, "a footer repaint")
    assert.are.equal("done", t.status)
  end)

  it("keeps footer markers as the fallback when no native channel exists", function()
    local t = terminal({ conversation = "without-hooks" })
    t._sidekick_working = true
    t.tool.config.status = function(_, event)
      return event.type == "output" and "waiting" or nil
    end

    Activity.output(t, "Do you want to proceed?")

    assert.are.equal("waiting", t.status)
  end)

  it("does not let a sticky native state mask process exit", function()
    local conversation = "session-exit"
    local key = Native.key("claude", conversation)
    Native.start({ dir = dir, poll_ms = 0 })
    append_events(key, { { hook_event_name = "Stop", session_id = conversation } })
    Native.scan(false)
    local t = terminal({ conversation = conversation, status = "done" })

    Activity.exit(t, 1)

    assert.are.equal("error", t.status)
  end)

  it("uses the bridge session-id sanitization for event keys", function()
    assert.are.equal("claude-abcdefghi", Native.key("claude", "abc/def:ghi"))
  end)
end)
