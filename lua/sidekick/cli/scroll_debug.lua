--- File-based scroll diagnostics. Enable with SIDEKICK_SCROLL_DEBUG=1 in the
--- environment; writes to stdpath("state")/sidekick-scroll.log.
local M = {}

local enabled = vim.env.SIDEKICK_SCROLL_DEBUG ~= nil
local path = vim.fn.stdpath("state") .. "/sidekick-scroll.log"

---@param msg string
function M.log(msg)
  if not enabled then
    return
  end
  local fd = io.open(path, "a")
  if not fd then
    return
  end
  fd:write(os.date("%H:%M:%S.") .. ("%03d"):format(math.floor((vim.uv.hrtime() / 1e6) % 1000)) .. " " .. msg .. "\n")
  fd:close()
end

---@return string
function M.path()
  return path
end

return M
