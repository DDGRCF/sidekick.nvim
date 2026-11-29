--- Cross-process single-writer ownership for provider conversations.
---
--- Unlike per-nvim-process guards, this lock is enforced by the kernel: resume
--- commands are wrapped in `flock -n <lockfile> -- <cmd>`, so the lock is held
--- for exactly the lifetime of the agent process (and inherited children).
--- Crash, reboot or editor exit all release it automatically, and the wrap
--- closes the check-then-spawn race between multiple nvim instances or the
--- headless remote.lua launcher: the loser's agent process never starts.
---
--- The lock file naming scheme is mirrored byte-for-byte by the Go bridge
--- (internal/writerlock), which uses the same checks to resolve conversation
--- ownership across mux and RPC sessions.
local Util = require("sidekick.util")

local M = {}

local available = nil ---@type boolean?

---@return boolean
function M.available()
  if available == nil then
    available = vim.fn.executable("flock") == 1
  end
  return available
end

---@return string
local function lock_dir()
  return vim.fn.stdpath("state") .. "/sidekick/writer-locks"
end

--- Lock path for a conversation. The id is hashed: ids are opaque provider
--- strings and must never leak path separators or overlong names into the
--- filesystem. `sha256` keeps the mapping deterministic across processes
--- (nvim, headless remote.lua and the Go bridge all compute it).
---@param provider string
---@param conv_id string
---@return string
function M.path(provider, conv_id)
  return ("%s/%s-%s.lock"):format(lock_dir(), provider, vim.fn.sha256(conv_id))
end

---@param provider string
---@param conv_id string
---@return "active"|"free"|"unknown"
function M.status(provider, conv_id)
  if type(conv_id) ~= "string" or conv_id == "" then
    return "free"
  end
  if not M.available() then
    return "unknown"
  end
  local path = M.path(provider, conv_id)
  if not vim.uv.fs_stat(path) then
    return "free"
  end
  local ok, result = pcall(function()
    return vim.system({ "flock", "-n", path, "-c", "true" }, { text = true }):wait()
  end)
  if not ok or type(result) ~= "table" then
    return "unknown"
  end
  if result.code == 0 then
    return "free"
  elseif result.code == 1 then
    return "active"
  end
  return "unknown"
end

--- Wrap a resume command so the agent process itself holds the conversation
--- writer lock for its lifetime. Returns the command unchanged when flock is
--- unavailable or there is no conversation id to guard — spawning must never
--- be blocked by the absence of the lock tooling.
---@param cmd string[]
---@param provider string
---@param conv_id? string
---@return string[]
function M.wrap(cmd, provider, conv_id)
  if type(conv_id) ~= "string" or conv_id == "" or not M.available() then
    return cmd
  end
  vim.fn.mkdir(lock_dir(), "p")
  local path = M.path(provider, conv_id)
  -- `-n`: never queue behind a live writer — a duplicate resume must fail fast
  -- instead of silently waiting to become a second writer later.
  -- flock has no `--` separator (it would exec `--` as the command); the file
  -- operand simply precedes the command argv, and agent binaries never start
  -- with a dash, so flock's option parsing cannot eat them.
  local wrapped = { "flock", "-n", path }
  vim.list_extend(wrapped, cmd)
  return wrapped
end

---@param conversation? sidekick.cli.Conversation
---@param fallback_provider? string
---@return "active"|"free"|"unknown"
function M.conversation_status(conversation, fallback_provider)
  if type(conversation) ~= "table" or type(conversation.id) ~= "string" or conversation.id == "" then
    return "free"
  end
  local provider = conversation.provider or fallback_provider
  if type(provider) ~= "string" or provider == "" then
    return "unknown"
  end
  return M.status(provider, conversation.id)
end

return M
