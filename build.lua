-- lazy.nvim runs this file on install and update, including headless sync.
if
  vim.fn.has("linux") == 0
  or vim.env.SSH_CONNECTION
  or vim.env.SSH_TTY
  or vim.env.SIDEKICK_ICONS == "0"
  or not (vim.env.KITTY_WINDOW_ID or vim.env.TERM == "xterm-kitty")
  or vim.fn.executable("bash") == 0
  or vim.fn.executable("fc-cache") == 0
then
  return
end

local root = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local script = vim.fs.joinpath(root, "scripts", "install-icons")
local async = package.loaded["lazy.async"]
local task = async and async.running and async.running()
local cmd = { "bash", script, "--auto" }
local result
if task then
  -- Keep the build pending without blocking the editor during fc-cache.
  vim.system(cmd, { text = true }, vim.schedule_wrap(function(output)
    result = output
    task:resume()
  end))
  task:suspend()
else
  result = vim.system(cmd, { text = true }):wait()
end
if result.code ~= 0 then
  vim.notify("Sidekick Icons: " .. vim.trim(result.stderr or ""), vim.log.levels.WARN)
end
