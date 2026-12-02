--- Opt-in timing probes for the CLI hot paths.
---
--- Neovim has one thread: any blocking call inside a plugin stops the whole
--- editor, including every other agent window. This module makes such a stall
--- visible by writing a plain log file instead of a notification (notifications
--- cannot render while the loop is blocked).
---
--- Enable with `SIDEKICK_PERF=1 nvim`, or `debug = true` in the sidekick
--- config. Both are off by default and cost one table lookup per call.
local Config = require("sidekick.config")

local M = {}

--- Spans slower than this are logged, in milliseconds. Shorter ones are noise.
local THRESHOLD_MS = 20

--- A gap between watchdog ticks longer than this means the event loop was
--- blocked; that is the number we are hunting, in milliseconds.
local STALL_MS = 100

--- The span currently running, so a stall can name the call that blocked. The
--- epilogue cannot run while the loop is blocked, which is what makes this
--- work: the watchdog fires immediately after the block and still sees it set.
local current ---@type string?

local watching = false

--- Hard cap so a stall that produces thousands of slow spans cannot turn the
--- probe into the thing that is slow.
local MAX_LINES = 5000
local written = 0

function M.enabled()
  return vim.env.SIDEKICK_PERF == "1" or Config.debug == true
end

---@return string
function M.path()
  return Config.state("perf.log")
end

---@param line string
function M.write(line)
  if written >= MAX_LINES then
    return
  end
  written = written + 1
  local file = io.open(M.path(), "a")
  if not file then
    return
  end
  file:write(("%s %s\n"):format(os.date("%H:%M:%S"), line))
  file:close()
end

---@param label string
---@param fn fun(...):any
---@return any
function M.timed(label, fn, ...)
  if not M.enabled() then
    return fn(...)
  end
  local previous = current
  current = label
  local start = vim.uv.hrtime()
  local ok, result = pcall(fn, ...)
  local ms = (vim.uv.hrtime() - start) / 1e6
  current = previous
  if ms >= THRESHOLD_MS then
    M.write(("span %8.1fms  %s"):format(ms, label))
  end
  if not ok then
    M.write(("failed          %s: %s"):format(label, tostring(result)))
    error(result, 0)
  end
  return result
end

--- Report event-loop stalls and the span that was running when they happened.
--- Idempotent; does nothing unless the probes are enabled.
function M.watch()
  if watching or not M.enabled() then
    return
  end
  watching = true
  M.write(("--- started (threshold %dms, stall %dms) pid %d"):format(THRESHOLD_MS, STALL_MS, vim.fn.getpid()))
  local interval = 20
  local timer = vim.uv.new_timer()
  local last = vim.uv.hrtime()
  timer:start(
    interval,
    interval,
    vim.schedule_wrap(function()
      local gap = (vim.uv.hrtime() - last) / 1e6
      last = vim.uv.hrtime()
      -- The timer itself cannot fire while the loop is blocked, so a late tick
      -- is exactly the length of the blockage.
      if gap >= STALL_MS then
        M.write(("STALL %8.1fms  during: %s"):format(gap, current or "(idle)"))
      end
    end)
  )
end

return M
