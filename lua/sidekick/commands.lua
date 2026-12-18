local Util = require("sidekick.util")

local M = {}

local function icons(status)
  local script = vim.api.nvim_get_runtime_file("scripts/install-icons", false)[1]
  if not script or vim.fn.executable("bash") == 0 or vim.fn.has("linux") == 0 then
    return Util.warn("Automatic icon setup requires Linux, Kitty and the bundled installer")
  end
  local cmd = { "bash", script }
  if status then
    cmd[3] = "--status"
  end
  vim.system(cmd, { text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then
      return Util.error("Sidekick Icons: " .. vim.trim(result.stderr or ""))
    end
    local message = vim.trim(result.stdout)
    if status then
      message = message .. (vim.env.SIDEKICK_ICONS == "1" and "\nSession flag on" or "\nSession flag off")
    end
    Util.info(message)
  end))
end

---@alias sidekick.command.Args table<string, any>
---@alias sidekick.command.Fn fun(args: sidekick.command.Args)
---@alias sidekick.command.Cmd sidekick.command.Fn | table<string, sidekick.command.Cmd>

---@type sidekick.command.Cmd
M.commands = {
  icons = {
    install = function()
      icons(false)
    end,
    status = function()
      icons(true)
    end,
  },
  nes = {
    apply = function()
      require("sidekick.nes").apply()
    end,
    accept = function()
      require("sidekick.nes").accept()
    end,
    reject = function()
      require("sidekick.nes").reject()
    end,
    enable = function()
      require("sidekick.nes").enable(true)
    end,
    disable = function()
      require("sidekick.nes").enable(false)
    end,
    toggle = function()
      require("sidekick.nes").toggle()
    end,
    update = function()
      require("sidekick.nes").update()
    end,
    next = function()
      require("sidekick.nes").next()
    end,
    prev = function()
      require("sidekick.nes").prev()
    end,
    review = function()
      require("sidekick.nes").review()
    end,
    preview = function()
      require("sidekick.nes").preview()
    end,
    clear = function()
      require("sidekick.nes").clear()
    end,
    jump = function()
      require("sidekick.nes").jump()
    end,
  },
  cli = {
    new = function(opts)
      require("sidekick.cli").new(opts)
    end,
    fork = function(opts)
      require("sidekick.cli").fork(opts)
    end,
    reference = function(opts)
      require("sidekick.cli").reference(opts)
    end,
    switch = function(opts)
      require("sidekick.cli").switch(opts)
    end,
    next = function(opts)
      require("sidekick.cli").next(opts)
    end,
    prev = function(opts)
      require("sidekick.cli").prev(opts)
    end,
    rename = function(opts)
      require("sidekick.cli").rename(opts)
    end,
    move = function(opts)
      require("sidekick.cli").move(opts)
    end,
    resize = function(opts)
      require("sidekick.cli").resize(opts)
    end,
    sync = function(opts)
      require("sidekick.cli").sync(opts)
    end,
    show = function(opts)
      require("sidekick.cli").show(opts)
    end,
    toggle = function(opts)
      require("sidekick.cli").toggle(opts)
    end,
    zoom = function()
      require("sidekick.cli").zoom()
    end,
    hide = function(opts)
      require("sidekick.cli").hide(opts)
    end,
    close = function(opts)
      require("sidekick.cli").close(opts)
    end,
    attach = function(opts)
      require("sidekick.cli").attach(opts)
    end,
    detach = function(opts)
      require("sidekick.cli").detach(opts)
    end,
    kill = function(opts)
      require("sidekick.cli").kill(opts)
    end,
    sessions = function(opts)
      require("sidekick.cli").sessions(opts)
    end,
    focus = function(opts)
      require("sidekick.cli").focus(opts)
    end,
    select = function(opts)
      require("sidekick.cli").select(opts)
    end,
    send = function(opts)
      require("sidekick.cli").send(opts)
    end,
    prompt = function()
      require("sidekick.cli").prompt()
    end,
    status = function()
      require("sidekick.cli").status()
    end,
    workspace = {
      save = function()
        require("sidekick.cli").workspace("save")
      end,
      history = function(opts)
        require("sidekick.cli.session_picker").history(opts)
      end,
      list = function()
        require("sidekick.cli.session_picker").directories()
      end,
      select = function(opts)
        require("sidekick.cli.session_picker").pick(opts)
      end,
      restore = function(opts)
        require("sidekick.cli.workspace").start_restore(opts)
      end,
      status = function()
        require("sidekick.cli").workspace("status")
      end,
      clear = function(opts)
        require("sidekick.cli.workspace").clear(opts or {})
      end,
    },
  },
  debug = {
    nes = {
      add = function()
        require("sidekick.debug").nes_add()
      end,
      del = function()
        require("sidekick.debug").nes_del()
      end,
      patch = function()
        require("sidekick.debug").nes_patch()
      end,
      edit = function()
        require("sidekick.debug").nes_edit()
      end,
      inspect = function()
        require("sidekick.debug").nes_inspect()
      end,
    },
  },
}

---@param str string
---@param opts? {error?: boolean}
function M.argparse(str, opts)
  ---@type sidekick.command.Args
  local ret, ok = {}, true
  local env = setmetatable({ vim = vim }, {
    __newindex = function(_, k, v)
      ret[k] = v
    end,
    __index = function(_, k)
      return k
    end,
  })
  local function on_error(err)
    ok = false
    return (opts or {}).error ~= false and Util.error(("Invalid args: `%s`\nError: %s"):format(str, err))
  end
  xpcall(function()
    local chunk, err = load(str, "sidekick", "t", env)
    return chunk and (chunk() or true) or on_error(err)
  end, on_error)
  return ok and ret or nil
end

---@param str string
---@param opts? {error?: boolean}
---@overload fun(str: string): sidekick.command.Fn, sidekick.command.Args?
---@overload fun(str: string): string[]
function M.parse(str, opts)
  local parts = vim.split(str, "%s+")
  local cmd = M.commands
  while #parts > 0 and type(cmd) == "table" do
    if cmd[parts[1]] then
      cmd = cmd[table.remove(parts, 1)]
    else
      break
    end
  end
  if type(cmd) == "function" then
    if M.commands.cli and cmd == M.commands.cli.new and parts[1] and not parts[1]:find("=", 1, true) then
      local name = table.remove(parts, 1)
      local args = M.argparse(table.concat(parts, " "), opts)
      if args then
        args.name = name
      end
      return cmd, args
    end
    local workspace = M.commands.cli.workspace
    if
      workspace
      and (cmd == workspace.history or cmd == workspace.restore or cmd == workspace.select or cmd == workspace.clear or cmd == M.commands.cli.sessions)
      and parts[1]
      and not parts[1]:match("^%a+=")
    then
      local path = vim.trim(table.concat(parts, " "))
      if cmd ~= workspace.history and (path == "--all" or path == "--project") then
        return cmd, { scope = path:sub(3) }
      end
      if path:sub(1, 2) == "--" then
        return function()
          Util.warn("Unknown scope: " .. path)
        end, {}
      end
      if path ~= "" then
        path = path:gsub("^~/", vim.uv.os_homedir() .. "/"):gsub("\\ ", " ")
        return cmd, { cwd = path }
      end
    end
    -- attach/detach/kill take a bare positional session id (and ids like
    -- `tmux 1057011` contain spaces, which the Lua-expression argparser cannot
    -- read back), so the first word is the id and the rest are key=value args.
    if
      M.commands.cli
      and (cmd == M.commands.cli.attach or cmd == M.commands.cli.detach or cmd == M.commands.cli.kill)
      and parts[1]
      and not parts[1]:find("=", 1, true)
    then
      local id = table.remove(parts, 1)
      -- A mux session id contains spaces; everything up to the first key=value
      -- pair is the id, so re-join the words the parser split apart.
      while parts[1] and not parts[1]:find("=", 1, true) do
        id = id .. " " .. table.remove(parts, 1)
      end
      local args = M.argparse(table.concat(parts, " "), opts) or {}
      args.id = id
      return cmd, args
    end
    return cmd, M.argparse(table.concat(parts, " "), opts)
  end
  local prefix = #parts > 0 and parts[1] or ""
  ---@param key string
  return vim.tbl_filter(function(key)
    return key:find(prefix) == 1 and key ~= "debug"
  end, vim.tbl_keys(cmd))
end

---@param line string
function M.complete(line)
  line = line:gsub("^%s*Sidekick%s+", "")
  local action, path = line:match("^cli%s+workspace%s+(%a+)%s+(.*)$")
  if action == "restore" or action == "select" or action == "clear" or action == "history" then
    if path:sub(1, 1) == "-" and action ~= "history" then
      return vim.tbl_filter(function(flag)
        return vim.startswith(flag, path)
      end, { "--project", "--all" })
    end
    return vim.fn.getcompletion(path, "dir")
  end
  local tool = line:match("^cli%s+new%s+([^%s=]*)$")
  if tool then
    return vim.tbl_filter(function(name)
      return name:find(tool, 1, true) == 1
    end, vim.tbl_keys(require("sidekick.config").tools()))
  end
  local filter = line:match("^cli%s+switch%s+filter=([^%s]*)$")
  if filter then
    local names = require("sidekick.cli.agent_picker").filter_names()
    return vim.tbl_map(
      function(name)
        return "filter=" .. name
      end,
      vim.tbl_filter(function(name)
        return name:find(filter, 1, true) == 1
      end, names)
    )
  end
  local cmd = M.parse(line, { error = false })
  return type(cmd) == "table" and cmd or {}
end

---@param line vim.api.keyset.create_user_command.command_args
function M.cmd(line)
  local cmd, args = M.parse(line.args or "")
  if type(cmd) == "function" and args then
    if line.range and line.range > 0 then
      vim.fn.feedkeys("gv", "nx") -- restore visual selection
    end
    cmd(args)
  elseif type(cmd) == "table" and #cmd > 0 then
    Util.error(("Incomplete command: `%s`\nExpecting: `[%s]`"):format(line.args or "", table.concat(cmd, "|")))
  elseif type(cmd) ~= "function" then
    Util.error(("Invalid command: `%s`"):format(line.args or ""))
  end
end

return M
