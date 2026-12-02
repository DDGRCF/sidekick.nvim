--- Native agent lifecycle events, written by `scripts/sidekick-event-bridge`
--- from Claude-Code-compatible hooks (claude/codex/grok/devin/agy). One JSON
--- object per line:
---   stdpath("state")/sidekick/events/<tool>-<session_id>.jsonl
--- Native events win over footer text markers; markers stay as the fallback
--- for sessions without hook configuration.
local Util = require("sidekick.util")

local M = {}

---@class sidekick.cli.NativeEventState
---@field key string event-file key (`<tool>-<session_id>`)
---@field file string backing JSONL file
---@field event string native event name
---@field status sidekick.cli.ActivityStatus
---@field seq integer monotonically increasing event sequence
---@field at integer local monotonic timestamp in milliseconds
---@field session_id? string provider session id reported by the event

---@type table<string, sidekick.cli.NativeEventState>
local states = {}

---@class sidekick.cli.NativeEventFile
---@field key string
---@field offset integer
---@field pending string
---@field tool? string
---@field dynamic_session? boolean
---@field session_id? string

---@type table<string, sidekick.cli.NativeEventFile>
local files = {}

local seq = 0
local extra_files = {} ---@type table<string, boolean>
local started = false
local events_dir ---@type string?
local watcher ---@type uv.uv_fs_event_t?
local poll_timer ---@type uv.uv_timer_t?

local POLL_MS = 1000
local JSONL_SUFFIX = ".jsonl"

local function default_dir()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "sidekick", "events")
end

---@return string
function M.dir()
  return events_dir or default_dir()
end

--- Keep this in sync with the sanitization in scripts/sidekick-event-bridge.
---@param session_id string
---@return string
local function sanitize_session_id(session_id)
  return (session_id:gsub("[^%w_-]", ""))
end

---@param tool string
---@param session_id string
---@return string?
function M.key(tool, session_id)
  if type(tool) ~= "string" or tool == "" or type(session_id) ~= "string" or session_id == "" then
    return
  end
  return tool .. "-" .. sanitize_session_id(session_id)
end

---@param key string
---@return string
local function event_path(key)
  return vim.fs.joinpath(M.dir(), key .. JSONL_SUFFIX)
end

local EXACT_MAP = {
  -- Claude-Code-compatible hook lifecycle. `SubagentStop` is deliberately not
  -- here: a subagent can finish while the main agent continues working.
  UserPromptSubmit = "working",
  PreToolUse = "working",
  PostToolUse = "working",
  PreCompact = "working",
  PreInvocation = "working",
  Stop = "done",
  PostInvocation = "working",
  Notification = "waiting",
  PermissionRequest = "waiting",
  SessionStart = "idle",
  SessionEnd = "idle",

  -- Pi/OMP sideband lifecycle. Token deltas intentionally remain unmapped;
  -- only turn boundaries affect activity state.
  agent_start = "working",
  message_start = "working",
  toolcall_start = "working",
  tool_execution_start = "working",
  tool_execution_end = "working",
  ui_prompt_end = "working",
  agent_end = "done",
  agent_settled = "done",
  ui_prompt_start = "waiting",
  extension_ui_request = "waiting",
  session_start = "idle",
  session_end = "idle",

  -- Cursor native hooks (camelCase). Payloads carry `hook_event_name` and
  -- `conversation_id`; subagent/tab events stay unmapped deliberately.
  beforeSubmitPrompt = "working",
  preToolUse = "working",
  postToolUse = "working",
  preCompact = "working",
  stop = "done",
  sessionStart = "idle",
  sessionEnd = "idle",
}

--- Map a native event payload (or bare event name) to an activity status.
---@param event table|string
---@return sidekick.cli.ActivityStatus? status
---@return string? name
function M.map_event(event)
  local name = type(event) == "string" and event
    or type(event) == "table" and (event.hook_event_name or event.hookEventName or event.event or event.type or event.name)
    or nil
  if type(name) ~= "string" or name == "" then
    return
  end
  local exact = EXACT_MAP[name]
  if exact then
    return exact, name
  end
end

---@param path string
---@return string?
local function path_key(path)
  local name = vim.fs.basename(path)
  if name:sub(-#JSONL_SUFFIX) ~= JSONL_SUFFIX then
    return
  end
  local key = name:sub(1, -#JSONL_SUFFIX - 1)
  return key ~= "" and key or nil
end

--- Decode one JSONL row. Hook payloads can contain the user's prompt, so the
--- cached/emitted state intentionally keeps only lifecycle metadata.
---@param file sidekick.cli.NativeEventFile
---@param path string
---@param line string
---@param emit boolean
local function process_line(file, path, line, emit)
  line = line:gsub("\r$", "")
  if line == "" then
    return
  end
  local ok, payload = pcall(vim.json.decode, line)
  if not ok or type(payload) ~= "table" then
    return
  end
  local status, name = M.map_event(payload)
  if not status or not name then
    return
  end
  if name == "session_start" and type(payload.id) == "string" and payload.id ~= "" then
    file.session_id = payload.id
  end
  local session_id = payload.session_id or payload.sessionId or payload.conversationId
  if type(session_id) ~= "string" and name == "session_start" then
    session_id = payload.id
  end
  if type(session_id) ~= "string" then
    session_id = file.session_id
  end
  local key = file.key
  if file.dynamic_session and file.tool and type(session_id) == "string" and session_id ~= "" then
    key = M.key(file.tool, session_id) or key
  end
  seq = seq + 1
  ---@type sidekick.cli.NativeEventState
  local state = {
    key = key,
    file = path,
    event = name,
    status = status,
    seq = seq,
    at = vim.uv.now(),
    session_id = type(session_id) == "string" and session_id or nil,
  }
  states[key] = state
  -- A managed Pi/OMP sideband file is registered under the control-file id
  -- (the conversation id sidekick launches with), while its rows are rebound
  -- to the provider session id reported by `session_start`. Those two ids
  -- differ whenever pi resumes an existing session, so index the state under
  -- both: callers holding the conversation id keep resolving the same file
  -- instead of falling through to the footer/quiet fallback.
  if file.dynamic_session and type(file.key) == "string" and file.key ~= key then
    states[file.key] = state
  end
  if emit then
    Util.emit("SidekickCliNativeEvent", vim.deepcopy(state))
  end
end

---@param file sidekick.cli.NativeEventFile
---@param path string
---@param chunk string
---@param emit boolean
--- Split `chunk` into complete lines, holding back the tail that has no newline
--- yet.
---
--- The walk must not consume the buffer from the front: `pending = pending:sub(n)`
--- copies the whole remainder, so a 1.5MB file with 11857 lines copied roughly
--- 9GB and took seconds. Scanning forward with `find` and slicing once per line
--- keeps it linear.
local function process_chunk(file, path, chunk, emit)
  local pending = (file.pending or "") .. chunk
  local start = 1
  while true do
    local newline = pending:find("\n", start, true)
    if not newline then
      break
    end
    process_line(file, path, pending:sub(start, newline - 1), emit)
    start = newline + 1
  end
  file.pending = start > 1 and pending:sub(start) or pending
end

--- Read newly appended bytes from one event file. Incomplete trailing lines
--- stay buffered until the writer appends the rest of the JSON object.
---@param path string
---@param emit boolean
local function read_file(path, emit)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return
  end
  local key = path_key(path)
  if not key then
    return
  end
  local file = files[path]
  if not file then
    file = { key = key, offset = 0, pending = "" }
    files[path] = file
  end
  if stat.size < file.offset then
    -- Event files are append-only, but do not get stuck if a user truncates
    -- or replaces one while debugging hooks.
    file.offset = 0
    file.pending = ""
  end
  if stat.size == file.offset then
    return
  end
  local fd = io.open(path, "r")
  if not fd then
    return
  end
  fd:seek("set", file.offset)
  local chunk = fd:read("*a") or ""
  fd:close()
  file.offset = file.offset + #chunk
  process_chunk(file, path, chunk, emit)
end

--- Scan the event directory once. The poll timer is not just a fallback for
--- filesystems whose directory watcher misses events: registered Pi/OMP
--- sideband files live outside the watched directory, so polling is their
--- only pickup mechanism.
---@param emit? boolean emit newly discovered lifecycle events (default true)
function M.scan(emit)
  emit = emit ~= false
  local dir = M.dir()
  if not vim.uv.fs_stat(dir) then
    return
  end
  local ok, names = pcall(vim.fn.readdir, dir)
  if not ok or type(names) ~= "table" then
    return
  end
  local scanned = {} ---@type table<string, boolean>
  for _, name in ipairs(names) do
    if name:sub(-#JSONL_SUFFIX) == JSONL_SUFFIX then
      local path = vim.fs.joinpath(dir, name)
      scanned[path] = true
      read_file(path, emit)
    end
  end
  for path in pairs(extra_files) do
    if not scanned[path] then
      read_file(path, emit)
    end
  end
end

---@param filename? string
local function on_fs_event(filename)
  if not started then
    return
  end
  if type(filename) == "string" and filename ~= "" then
    read_file(vim.fs.joinpath(M.dir(), filename), true)
  else
    M.scan(true)
  end
end

--- Start watching the events directory. The watcher is lazy: activity code
--- starts it the first time a terminal has a native conversation id.
---@param opts? {dir?:string,poll_ms?:integer}
---@return boolean
--- Seed the current state of existing event files, once, off the main path.
---
--- `M.start` used to call `M.scan(false)` inline; see the note there for why that
--- froze the editor. Concurrent callers share a single deferred scan instead of
--- queueing one each.
local seed_pending = false

--- Run the deferred seed now. Exposed for tests and for callers that already
--- know they are off the interactive path.
---@return boolean seeded
function M.flush_seed()
  if M.seeded then
    return true
  end
  if not started then
    seed_pending = false
    return false
  end
  -- Seed with `emit = false`: these rows predate this editor, so replaying them
  -- would fire status transitions for agents it never saw.
  local ok, err = pcall(M.scan, false)
  seed_pending = false
  if not ok then
    Util.debug("Failed to seed native agent events", err)
    return false
  end
  M.seeded = true
  -- Rows appended while the seed was in flight were already consumed by the
  -- watcher, so nothing is replayed here.
  return true
end

function M.seed()
  if M.seeded or seed_pending then
    return
  end
  seed_pending = true
  vim.schedule(M.flush_seed)
end

---@param opts? {dir?:string, poll_ms?:integer}
function M.start(opts)
  opts = opts or {}
  local dir = vim.fs.normalize(opts.dir or events_dir or default_dir())
  if started and events_dir == dir then
    return true
  end
  if started then
    M.stop()
  end

  events_dir = dir
  vim.fn.mkdir(dir, "p")
  started = true

  -- Seed existing files without replaying them as live events. Resumed or
  -- externally attached sessions can still use their latest state, while new
  -- appended rows are the ones that drive immediate status transitions.
  --
  -- The seed is deferred: it parses every event file, which measured 7.5s on a
  -- machine with 132 files (4.9MB, ~23000 JSON lines), and `M.start` is reached
  -- from the very first PTY output — so it froze whichever editor opened an
  -- agent first. Until the seed finishes there is simply no native evidence yet,
  -- which is the same state as "no hooks configured": callers already fall back
  -- to footer markers.
  M.seed()

  local handle = vim.uv.new_fs_event()
  if handle then
    local ok, ret, err = pcall(function()
      return handle:start(dir, {}, function(_, filename)
        vim.schedule(function()
          on_fs_event(filename)
        end)
      end)
    end)
    if ok and ret ~= nil and ret ~= false then
      watcher = handle
    else
      Util.debug("Failed to watch native agent events", err or ret)
      if not handle:is_closing() then
        handle:close()
      end
    end
  end

  local poll_ms = opts.poll_ms == nil and POLL_MS or opts.poll_ms
  if type(poll_ms) == "number" and poll_ms > 0 then
    poll_timer = vim.uv.new_timer()
    if poll_timer then
      poll_timer:start(
        poll_ms,
        poll_ms,
        vim.schedule_wrap(function()
          if started then
            M.scan(true)
          end
        end)
      )
    end
  end

  return watcher ~= nil or poll_timer ~= nil
end

--- Stop watching. Cached states stay available so activity lookups remain
--- consistent while a watcher is restarted with another directory in tests.
function M.stop()
  started = false
  -- A restart may point at a different directory, or want a fresh seed after the
  -- files were replaced, so the deferred scan has to be allowed to run again.
  seed_pending = false
  M.seeded = nil
  if watcher then
    if not watcher:is_closing() then
      watcher:stop()
      watcher:close()
    end
    watcher = nil
  end
  if poll_timer then
    if not poll_timer:is_closing() then
      poll_timer:stop()
      poll_timer:close()
    end
    poll_timer = nil
  end
end

--- Reset all watcher state. Primarily used by tests; production watchers are
--- process-lifetime singletons because event files are append-only.
function M.reset()
  M.stop()
  states = {}
  files = {}
  extra_files = {}
  seq = 0
  events_dir = nil
  seed_pending = false
  M.seeded = nil
end

--- Register an out-of-band JSONL file for a managed provider session. Pi/OMP
--- write one events file per launched process; `session_start` rows inside
--- that file dynamically bind following rows to the provider session id.
---@param tool string
---@param key string fallback event key before the first session_start row
---@param path string
---@return boolean
function M.watch_file(tool, key, path)
  if
    type(tool) ~= "string"
    or tool == ""
    or type(key) ~= "string"
    or key == ""
    or type(path) ~= "string"
    or path == ""
  then
    return false
  end
  path = vim.fs.normalize(path)
  extra_files[path] = true
  local file = files[path]
  if not file then
    file = { key = key, offset = 0, pending = "" }
    files[path] = file
  else
    file.key = key
  end
  file.tool = tool
  file.dynamic_session = true
  M.start()
  read_file(path, false)
  return true
end

--- Read and return the current state for an event-file key.
---@param key string
---@return sidekick.cli.ActivityStatus? status
---@return sidekick.cli.NativeEventState? state
function M.status_key(key)
  if type(key) ~= "string" or key == "" then
    return
  end
  M.start()
  -- Before the deferred seed lands, `states` is empty. Reading just this one
  -- file costs ~5ms and keeps the answer correct; scanning everything here is
  -- what used to freeze the editor for seconds.
  if not M.seeded then
    read_file(event_path(key), false)
  end
  local state = states[key]
  return state and state.status or nil, state
end

--- Read the newest lifecycle state of a provider session.
---@param tool string
---@param session_id string
---@return sidekick.cli.ActivityStatus? status
---@return sidekick.cli.NativeEventState? state
function M.status(tool, session_id)
  local key = M.key(tool, session_id)
  if not key then
    return
  end
  return M.status_key(key)
end

return M
