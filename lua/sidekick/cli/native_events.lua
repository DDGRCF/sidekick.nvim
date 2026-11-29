--- Native agent lifecycle events, written by `scripts/sidekick-event-bridge`
--- from Claude-Code-compatible hooks (claude/codex/grok/devin/agy) or the pi
--- extension sideband. One JSON object per line:
---   stdpath("state")/sidekick/events/<tool>-<session_id>.jsonl
--- Native events win over footer text markers; markers stay as the fallback
--- for sessions without hook configuration.
local M = {}

---@type table<string, string> tool-session -> activity status
local states = {}

local MAP = {
  UserPromptSubmit = "working",
  PreToolUse = "working",
  PostToolUse = "working",
  PreInvocation = "working",
  Stop = "done",
  PostInvocation = "done",
  agent_settled = "done",
  Notification = "waiting",
  PermissionRequest = "waiting",
  ui_prompt_start = "waiting",
  SessionEnd = "idle",
}

local function events_dir()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "sidekick", "events")
end

--- Read the newest event of a session file and fold it into a status.
---@param tool string
---@param session_id string
---@return sidekick.cli.ActivityStatus?
function M.status(tool, session_id)
  if type(session_id) ~= "string" or session_id == "" then
    return
  end
  local key = tool .. "-" .. session_id:gsub("[^%w_-]", "")
  local file = vim.fs.joinpath(events_dir(), key .. ".jsonl")
  local stat = vim.uv.fs_stat(file)
  if not stat then
    return states[key]
  end
  local fd = io.open(file, "r")
  if not fd then
    return states[key]
  end
  fd:seek("set", math.max(0, stat.size - 8192))
  local chunk = fd:read("*a") or ""
  fd:close()
  local latest
  for line in chunk:gmatch("[^\n]+") do
    local ok, ev = pcall(vim.json.decode, line)
    if ok and type(ev) == "table" then
      latest = ev.hook_event_name or ev.event or ev.type or latest
    end
  end
  if latest and MAP[latest] then
    states[key] = MAP[latest]
  end
  return states[key]
end

return M
