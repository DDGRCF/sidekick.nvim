local Activity = require("sidekick.cli.activity")
local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Session = require("sidekick.cli.session")
local Util = require("sidekick.util")

-- Every bundled CLI now runs in fullscreen mode and owns the whole grid. The
-- notes below document the inline-rendering problems that originally motivated
-- the switch: inline CLIs drew the input dock right below the transcript, so a
-- short session left it floating above the window bottom, and that layout was
-- the CLI's own — a pty resize could not move it (measured on agy: row 18 of
-- 40 before a resize, row 16 after 40→39→40), and `virt_lines_above` does not
-- render in a terminal buffer.
--
-- What *is* fixable is the off-by-one this used to add on top: the panel draws a
-- `winbar` in one of the window's grid rows, and `nvim_win_get_height` counts it
-- while `winheight()` does not. Sizing the pty from the former handed each CLI
-- one row more than it could paint, pushing its bottom row out of the viewport
-- and, on `agy`, merging the notice text into the separator border. Both the
-- spawn path (`start_job`) and the resize path (`panel.sync_pty_size`) measure
-- the text area now.
--
-- Alternate-screen providers are unaffected: they own the whole pty grid.
--
-- TODO(cli): a slash dropdown permanently lifts the dock.
--
-- Opening `/model`, `/thinking` or any autocomplete list pushes the dock up and
-- closing the list does not bring it back. Measured on `pi --tui-mode regular`
-- in a 24 row pty, with a transcript that already fills the screen: the dock
-- sits at row 20, typing `/` moves it to row 14, Escape leaves it at row 14.
-- `agy` behaves the same way (row 18 -> 15 of 40).
--
-- A pty resize round trip does fix it, and only for some CLIs: `jobresize(w,
-- h-1)` immediately followed by `jobresize(w, h)` puts the `pi` dock back on
-- row 20, while `agy` ignores the relayout entirely. So the fix itself is sound
-- and is what this used to do; the blocker is knowing *when* to nudge from
-- inside Neovim. Every signal tried so far is either unavailable or fires on a
-- legitimate layout change:
--
--   * blank rows below the last painted line: negative once the transcript
--     fills the screen (measured -30), so it never fires when it matters;
--   * a growing gap above known content: `/clear`, `Ctrl+L` and `/compact`
--     shorten the transcript and look identical;
--   * `nvim_win_get_cursor`: a terminal buffer always reports `{1, 0}`, the real
--     cursor lives in the pty;
--   * the agent's own CUP sequences: Neovim does not retain escape sequences in
--     the terminal buffer, so there is nothing to parse;
--   * tmux/zellij cursor position: the only signal that tracks the dock row
--     correctly, but it is not readable from inside the embedded pty.
--
-- Pick this up once a reliable dock-row signal exists. Options seen while
-- investigating, in rough order of robustness: a `:Sidekick cli redock` command
-- that nudges on demand (no detection at all); trigger on a known dropdown
-- footer (`↓ N more` for `pi`, `↑/↓ Navigate` for `agy`) within a short window
-- of the dropdown closing; or a per-tool `M:tui_row()` hook that a tool config
-- can implement when its TUI exposes a queryable cursor position.

---@class sidekick.cli.terminal.Cmd
---@field name string Name of the tool
---@field cmd string[] Command to run the CLI tool
---@field env? table<string, string> Environment variables to set when running the command

---@class sidekick.cli.Terminal: sidekick.cli.Session
---@field opts sidekick.win.Opts
---@field group integer
---@field ctime integer
---@field atime integer
---@field closed? boolean
---@field timer? uv.uv_timer_t
---@field send_queue string[]
---@field job? integer
---@field buf? integer
---@field win? integer
---@field scrollback? sidekick.cli.Scrollback
---@field normal_mode? boolean
---@field status? sidekick.cli.ActivityStatus
---@field last_activity? integer
---@field activity_timer? uv.uv_timer_t
---@field output_timer? uv.uv_timer_t
---@field _sidekick_pending_text? boolean
---@field _sidekick_working? boolean
---@field _sidekick_unread? boolean
---@field _sidekick_ready? boolean
---@field _sidekick_send_scheduled? boolean
---@field _sidekick_output_scheduled? boolean
---@field _sidekick_output_chunks? table<integer, string>
---@field _sidekick_output_first? integer
---@field _sidekick_output_last? integer
---@field _sidekick_output_bytes? integer
local M = {}
M.__index = M
M.priority = 100
M.external = false

local READY_MAX_WAIT = 5000 -- ms
local READY_CHECK_INTERVAL = 100 -- ms
local READY_INIT_DELAY = 500 -- ms
local READY_INIT_LINES = 5
local SEND_DELAY = 100 --ms
local OUTPUT_FLUSH_DELAY = 50 -- ms
local OUTPUT_MAX_BYTES = 64 * 1024
local OUTPUT_MAX_CHUNKS = 256
local TERM_CLOSE_ERROR_DELAY = 3000 -- ms if the terminal errored, don't close the window
local TERM_CLOSE_DELAY = 500 -- ms if the terminal closed too quickly, don't close the window

M.terminals = {} ---@type table<string, sidekick.cli.Terminal>

---@generic T: table
---@param ... T
---@return T
local function merge(...)
  return vim.tbl_deep_extend("force", ...)
end

---@type vim.wo
local wo = {
  winhighlight = table.concat({
    "Normal:SidekickChat",
    "NormalFloat:SidekickChat",
    "NormalNC:SidekickChat",
    "EndOfBuffer:SidekickChat",
    "SignColumn:SidekickChat",
    "WinBar:SidekickCliTab",
    "WinBarNC:SidekickCliTab",
    "WinSeparator:SidekickFloatBorder",
    "FloatBorder:SidekickFloatBorder",
    "FloatTitle:SidekickFloatTitle",
  }, ","),
  colorcolumn = "",
  cursorcolumn = false,
  cursorline = false,
  fillchars = "eob: ",
  list = false,
  listchars = "tab:  ",
  number = false,
  relativenumber = false,
  sidescrolloff = 0,
  signcolumn = "no", -- left padding interferes with terminal reflow, so disable
  statuscolumn = "", -- left padding interferes with terminal reflow, so disable
  spell = false,
  wrap = false,
}

---@type vim.bo
local bo = {
  swapfile = false,
  filetype = "sidekick_terminal",
}

---@param session sidekick.cli.Terminal
---@return string
local function buffer_name(session)
  local id = session.instance_id or session.id or session.buf
  return ("sidekick://agent/%s"):format(tostring(id))
end

---@param name string
---@param buf integer
---@return boolean
local function buffer_name_exists(name, buf)
  for _, existing in ipairs(vim.api.nvim_list_bufs()) do
    if existing ~= buf and vim.api.nvim_buf_is_valid(existing) and vim.api.nvim_buf_get_name(existing) == name then
      return true
    end
  end
  return false
end

---@param session sidekick.cli.Terminal
---@return string
local function unique_buffer_name(session)
  local base = buffer_name(session)
  if not session.buf or not buffer_name_exists(base, session.buf) then
    return base
  end

  local suffix = tostring(session.buf)
  local name = ("%s-%s"):format(base, suffix)
  local attempt = 1
  while buffer_name_exists(name, session.buf) do
    attempt = attempt + 1
    name = ("%s-%s-%d"):format(base, suffix, attempt)
  end
  return name
end

---@param session_id string
function M.get(session_id)
  return M.terminals[session_id]
end

---@return sidekick.cli.session.State[]
function M.sessions()
  return vim.tbl_values(M.terminals)
end

---@param opts sidekick.cli.session.Opts
function M.new(opts)
  opts.backend = "terminal"
  return Session.new(opts) --[[@as sidekick.cli.Terminal]]
end

function M:init()
  self.opts = vim.deepcopy(Config.cli.win)
  self.ctime = vim.uv.hrtime()
  self.atime = self.ctime
  self.send_queue = {}
  self._sidekick_output_chunks = {}
  self._sidekick_output_first = 1
  self._sidekick_output_last = 0
  self._sidekick_output_bytes = 0
  self._sidekick_output_pending = false
  self.status = self.status or "idle"
  self.group = vim.api.nvim_create_augroup("sidekick_cli_" .. self.id, { clear = true })
  M.terminals[self.id] = self
  if Config.cli.win.config then
    Config.cli.win.config(self)
  end
  self.scrollback = require("sidekick.cli.scrollback").new(self)
  return self
end

---@param output? string
function M:_queue_output(output)
  if output == "" or self.closed then
    return
  end

  self._sidekick_output_pending = true
  if output then
    local chunks = self._sidekick_output_chunks or {}
    local first = self._sidekick_output_first or 1
    local last = self._sidekick_output_last or 0
    local bytes = self._sidekick_output_bytes or 0
    if #output >= OUTPUT_MAX_BYTES then
      chunks = { output:sub(-OUTPUT_MAX_BYTES) }
      first, last, bytes = 1, 1, OUTPUT_MAX_BYTES
    else
      last = last + 1
      chunks[last] = output
      bytes = bytes + #output
      while first <= last and (bytes > OUTPUT_MAX_BYTES or last - first + 1 > OUTPUT_MAX_CHUNKS) do
        bytes = bytes - #chunks[first]
        chunks[first] = nil
        first = first + 1
      end
    end
    self._sidekick_output_chunks = chunks
    self._sidekick_output_first = first
    self._sidekick_output_last = last
    self._sidekick_output_bytes = bytes
  end

  if self._sidekick_output_scheduled then
    return
  end
  self._sidekick_output_scheduled = true
  self.output_timer = self.output_timer or vim.uv.new_timer()
  if not self.output_timer then
    return vim.schedule(function()
      self._sidekick_output_scheduled = false
      self:_flush_output()
    end)
  end
  self.output_timer:start(OUTPUT_FLUSH_DELAY, 0, function()
    vim.schedule(function()
      self:_flush_output()
    end)
  end)
end

function M:_flush_output()
  if require("sidekick.cli.perf").enabled() then
    return require("sidekick.cli.perf").timed("terminal.flush_output " .. self.id, M.flush_output_impl, self)
  end
  return M.flush_output_impl(self)
end

function M:flush_output_impl()
  if self.output_timer and not self.output_timer:is_closing() then
    self.output_timer:stop()
  end
  self._sidekick_output_scheduled = false
  local pending = self._sidekick_output_pending
  local chunks = self._sidekick_output_chunks
  local first = self._sidekick_output_first or 1
  local last = self._sidekick_output_last or 0
  self._sidekick_output_pending = false
  self._sidekick_output_chunks = {}
  self._sidekick_output_first = 1
  self._sidekick_output_last = 0
  self._sidekick_output_bytes = 0
  if self.closed or not pending then
    return
  end

  local output ---@type string?
  if chunks and first <= last then
    local parts = {}
    for i = first, last do
      parts[#parts + 1] = chunks[i]
    end
    output = table.concat(parts, "\n")
  end
  Activity.output(self, output)
end

---@param buf integer
---@param first integer
---@param last integer
function M:_on_lines(buf, first, last)
  if first == last then
    return
  end
  local config = self.tool and self.tool.config
  if type(config and config.status) ~= "function" then
    self:_queue_output()
    return
  end
  local output = table.concat(vim.api.nvim_buf_get_lines(buf, first, last, false), "\n")
  self:_queue_output(output)
end

function M:attach() end

---@param line string
local function has_content(line)
  return line ~= ""
end

---@param line string
local function has_non_whitespace(line)
  return line:find("%S") ~= nil
end

---@param buf integer
---@param predicate fun(line:string):boolean
---@param count? integer
---@return integer
local function last_matching_line(buf, predicate, count)
  local check_end = count or vim.api.nvim_buf_line_count(buf)
  while check_end > 0 do
    local chunk_size = math.min(check_end, 100)
    local start_line = check_end - chunk_size
    local tail = vim.api.nvim_buf_get_lines(buf, start_line, check_end, false)
    for i = #tail, 1, -1 do
      if predicate(tail[i]) then
        return start_line + i
      end
    end
    check_end = start_line
  end
  return 0
end

---@return integer
function M:_ready_line_count()
  local count = vim.api.nvim_buf_line_count(self.buf)
  if count <= READY_INIT_LINES then
    return count
  end
  return last_matching_line(self.buf, has_content, count)
end

---@param line integer
---@return boolean
function M:_ready_cursor(line)
  -- The window cursor only follows the terminal cursor in terminal mode.
  -- Background sessions can already have stable output while it stays at line 1.
  return not self:is_focused() or vim.fn.mode() ~= "t" or line > 3
end

--- Dump terminal scrollback lines.
--- For mux-backed terminals, delegates to parent:dump().
--- For direct terminals, returns the bounded tail of terminal lines.
---@param max_lines? integer
---@return string?
function M:dump(max_lines)
  if self.parent and type(self.parent.dump) == "function" then
    return self.parent:dump()
  end
  if not self:buf_valid() then
    return
  end
  local max = max_lines
    or (type(Config.cli.scrollback) == "table" and Config.cli.scrollback.dump)
    or (Config.cli.mux and Config.cli.mux.dump)
    or 2000
  local count = vim.api.nvim_buf_line_count(self.buf)
  if count == 0 then
    return ""
  end
  local last_non_blank = last_matching_line(self.buf, has_non_whitespace, count)
  if last_non_blank == 0 then
    return ""
  end
  local start_line = math.max(0, last_non_blank - max)
  local lines = vim.api.nvim_buf_get_lines(self.buf, start_line, last_non_blank, false)
  for i, line in ipairs(lines) do
    if line:sub(-1) == "\r" then
      lines[i] = line:sub(1, -2)
    end
  end
  return table.concat(lines, "\n")
end

---@param max_lines? integer|(fun(output?:string))
---@param cb? fun(output?:string)
function M:dump_async(max_lines, cb)
  ---@type (fun(output?:string))?
  local callback = type(max_lines) == "function" and max_lines or cb
  local lines = type(max_lines) == "number" and max_lines or nil
  if self.parent and type(self.parent.dump_async) == "function" then
    if callback then
      return self.parent:dump_async(callback)
    end
    return
  end
  vim.schedule(function()
    if callback then
      callback(self:dump(lines))
    end
  end)
end

function M:is_running()
  return self.job and vim.fn.jobwait({ self.job }, 0)[1] == -1
end

function M:buf_valid()
  return self.buf and vim.api.nvim_buf_is_valid(self.buf)
end

local EDITOR_PROCS = {
  nvim = true,
  vim = true,
  vi = true,
  view = true,
  nano = true,
  hx = true,
  helix = true,
  emacs = true,
  emacsclient = true,
  micro = true,
  kak = true,
}

--- Whether a terminal editor (like a nested `$EDITOR=nvim` spawned by the
--- agent with <C-g>) is running inside this terminal's process tree.
---@return boolean
function M:editor_active()
  local root = self.pids and self.pids[1]
  if not root then
    return false
  end
  for _, pid in ipairs(require("sidekick.cli.procs").pids(root)) do
    if pid ~= root then
      local ok, proc = pcall(vim.api.nvim_get_proc, pid)
      local name = ok and proc and proc.name or nil
      if name and EDITOR_PROCS[vim.fs.basename(name):lower()] then
        return true
      end
    end
  end
  return false
end

function M:win_valid()
  return self:window() ~= nil
end

function M:window()
  local win = Panel.win(self)
  if win then
    self.win = win
    return win
  end
  if self:buf_valid() then
    return vim.tbl_filter(function(w)
      return vim.api.nvim_win_get_buf(w) == self.buf
    end, vim.api.nvim_list_wins())[1] or nil
  end
end

---@param buf? integer
function M:bo(buf)
  local default_bo = vim.deepcopy(bo)
  local limit = type(Config.cli.scrollback) == "table" and Config.cli.scrollback.limit
  if limit then
    default_bo.scrollback = limit
  end
  for k, v in pairs(merge(default_bo, self.opts.bo)) do
    ---@diagnostic disable-next-line: no-unknown
    vim.bo[buf or self.buf][k] = v
  end
end

---@param opts? vim.wo
function M:wo(opts)
  local win = self:window()
  if not win then
    return
  end
  local defaults = vim.deepcopy(wo)
  if win == vim.api.nvim_get_current_win() then
    defaults.winhighlight = defaults.winhighlight:gsub("SidekickFloatBorder", "SidekickFloatBorderActive")
  end
  for k, v in pairs(merge(defaults, vim.deepcopy(self.opts.wo), opts or {})) do
    vim.api.nvim_set_option_value(k, v, { win = win, scope = "local" })
  end
end

function M:start()
  if self:is_running() then
    return
  end

  self.buf = vim.api.nvim_create_buf(false, true)
  Activity.starting(self)
  self:bo()
  vim.b[self.buf].sidekick_cli = self.tool
  vim.b[self.buf].sidekick_session_id = self.id

  self:keys()
  if not self.hidden then
    self:open_win()
  end

  vim.api.nvim_buf_attach(self.buf, false, {
    on_lines = function(_, buf, _, first, _, last)
      self:_on_lines(buf, first, last)
    end,
  })

  -- track if we are in normal mode or terminal mode
  vim.api.nvim_create_autocmd({ "TermLeave", "TermEnter" }, {
    group = self.group,
    callback = function()
      if not Activity.focus(self) then
        return
      end
      -- schedule to make sure we're still in mormal mode and in the terminal window
      vim.schedule(function()
        self.normal_mode = vim.fn.mode() ~= "t" and self:is_focused()
        Panel.refresh(self.id)
      end)
    end,
  })

  -- Restore the terminal mode and acknowledge output when entering the
  -- agent from any other UI.
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = self.group,
    callback = function()
      if not Activity.focus(self) then
        return
      end
      self.atime = vim.uv.hrtime()
      if self.normal_mode then
        vim.cmd.stopinsert()
      else
        vim.cmd.startinsert()
      end
    end,
  })

  vim.api.nvim_create_autocmd("TermClose", {
    group = self.group,
    buffer = self.buf,
    callback = function()
      self:_flush_output()
      Activity.exit(self, vim.v.event.status)
      local ms = (vim.uv.hrtime() - self.atime) / 1e6
      if ms < TERM_CLOSE_DELAY then
        -- don't close if the terminal closed too quickly
        return
      elseif vim.v.event.status ~= 0 and ms < TERM_CLOSE_ERROR_DELAY then
        -- don't close if the terminal failed to start
        return
      end
      vim.schedule(function()
        self:close()
      end)
    end,
  })

  local fix_cursorline = Util.debounce(function()
    self:fix_cursorline()
  end, 50)

  vim.api.nvim_create_autocmd({ "TermLeave", "TermEnter", "WinEnter", "WinLeave", "TermOpen" }, {
    group = self.group,
    callback = fix_cursorline,
  })

  local norm_cmd = vim.deepcopy(self.tool.cmd) ---@type string|string[]
  if vim.fn.has("win32") == 1 then
    local cmd1 = vim.fn.exepath(norm_cmd[1])
    if cmd1 == "" or not cmd1:find("%.exe$") then
      norm_cmd = table.concat(self.tool.cmd, " ")
    else
      norm_cmd[1] = cmd1
    end
  end

  local agent_buffer_name = unique_buffer_name(self)

  local ready = assert(vim.uv.new_timer())
  local ready_start = vim.uv.hrtime()
  local ready_init ---@type integer?
  local ready_lines = 0

  local close = function()
    if not ready:is_closing() then
      ready:stop()
      ready:close()
    end
  end

  local on_ready = function()
    close()
    vim.schedule(function()
      self:on_ready()
    end)
  end

  ready:start(
    READY_CHECK_INTERVAL,
    READY_CHECK_INTERVAL,
    vim.schedule_wrap(function()
      local elapsed = (vim.uv.hrtime() - ready_start) / 1e6 -- ms
      if not self:buf_valid() then
        return close()
      end
      if elapsed > READY_MAX_WAIT then
        return on_ready() -- timeout
      end
      if not self:win_valid() then
        return -- wait for the window to be ready
      end
      local lines = self:_ready_line_count()
      local win = self:window()
      local cursor = win and vim.api.nvim_win_get_cursor(win) or { 1, 0 }
      if lines > READY_INIT_LINES and self:_ready_cursor(cursor[1]) then
        ready_init = ready_init or vim.uv.hrtime()
        if lines ~= ready_lines then
          ready_lines = lines
          ready_init = vim.uv.hrtime()
        end
        local init_elapsed = (vim.uv.hrtime() - ready_init) / 1e6 -- ms
        if init_elapsed > READY_INIT_DELAY then
          return on_ready()
        end
      end
    end)
  )

  self.timer = vim.uv.new_timer()

  local function start_job()
    -- The panel draws a `winbar`, which occupies one of the window's grid
    -- rows, and Neovim does not export the resulting text-area size to a
    -- `term=true` job. Seeding the pty from `nvim_win_get_height` therefore
    -- hands the CLI one row more than it can paint, and its last row scrolls
    -- out of view (`pi` renders its status line on that row). Use the real
    -- text height so the first frame already fits.
    local win = self:window()
    local lines = win and vim.fn.winheight(win) or nil
    local columns = win and vim.api.nvim_win_get_width(win) or nil
    ---@type table<string, string|false>
    local env = vim.tbl_extend("force", {}, vim.uv.os_environ(), self.tool.config.env or {}, self.tool.env or {}, {
      NVIM = vim.v.servername,
      NVIM_LISTEN_ADDRESS = false,
      NVIM_LOG_FILE = false,
      VIM = false,
      VIMRUNTIME = false,
      TERM = "xterm-256color",
      LINES = lines and tostring(lines) or nil,
      COLUMNS = columns and tostring(columns) or nil,
    })
    -- add support for clearing env vars
    for k, v in pairs(env) do
      if v == false then
        env[k] = nil
      end
    end
    self.job = vim.fn.jobstart(norm_cmd, {
      cwd = self.cwd,
      term = true,
      clear_env = true,
      env = not vim.tbl_isempty(env) and env or nil,
    })
  end
  local job_win = self:window()
  local ok, err = pcall(job_win and vim.api.nvim_win_call or vim.api.nvim_buf_call, job_win or self.buf, start_job)
  if not ok then
    Util.error(("Failed to run `%s`: %s"):format(table.concat(self.tool.cmd, " "), tostring(err)))
    self:close()
    return
  end

  if self.job <= 0 then
    if vim.fn.executable(self.tool.cmd[1]) == 0 then
      Util.error(("`%s` is not installed?"):format(self.tool.cmd[1]))
    else
      Util.error(("Failed to run `%s`"):format(table.concat(self.tool.cmd, " ")))
    end
    self:close()
    return
  end
  local ok, err = pcall(vim.api.nvim_buf_set_name, self.buf, agent_buffer_name)
  if not ok then
    close()
    Util.error(("Failed to name `%s`: %s"):format(table.concat(self.tool.cmd, " "), tostring(err)))
    self:close()
    return
  end
  self.pids = { vim.fn.jobpid(self.job) }
  self.started = true

  if Config.cli.watch then
    require("sidekick.cli.watch").enable()
  end
end

function M:fix_cursorline()
  if not self:win_valid() then
    return
  end
  self:wo({ cursorline = vim.fn.mode() ~= "t" and vim.api.nvim_get_current_win() == self:window() })
end

function M:on_ready()
  -- Capture native session metadata before the ready event triggers a workspace save.
  -- Tools that resolve sessions over the network do it asynchronously so a slow
  -- provider API cannot freeze the editor right after the agent opens.
  local resume = require("sidekick.cli.resume")
  local captured = resume.capture_async(self, function()
    local Workspace = require("sidekick.cli.workspace")
    if Config.cli.workspace.enabled and Config.cli.workspace.autosave and not Workspace.restoring then
      pcall(Workspace.save, { silent = true })
    end
  end)
  if not captured then
    resume.capture(self)
  end
  Activity.ready(self)
  self._sidekick_ready = true
  self:_schedule_send(0)
end

---@param delay? integer
function M:_schedule_send(delay)
  if self.closed or not self._sidekick_ready or self._sidekick_send_scheduled or #self.send_queue == 0 then
    return
  end
  self._sidekick_send_scheduled = true
  self.timer:start(delay or SEND_DELAY, 0, function()
    vim.schedule(function()
      self._sidekick_send_scheduled = false
      local next = table.remove(self.send_queue, 1) ---@type string?
      if next and self:is_running() then
        next = next:gsub("\r\n", "\n") -- normalize line endings
        -- Use nvim_put to send input to the terminal instead of
        -- nvim_chan_send to better simulate user input.
        vim.api.nvim_buf_call(self.buf, function()
          vim.api.nvim_put(vim.split(next, "\n", { plain = true }), "c", false, true)
        end)
        if self:is_focused() then
          vim.cmd.startinsert()
        end
      end
      self:_schedule_send()
    end)
  end)
end

function M:open_win()
  if self:is_open() or not self.buf then
    return
  end
  Panel.show(self, false)
end

function M:focus()
  self:show()
  if not self:is_running() then
    return self
  end
  Panel.show(self, true)
  return self
end

function M:blur()
  if not self:is_focused() then
    return
  end
  vim.cmd.wincmd("p")
  vim.cmd.stopinsert()
end

function M:is_focused()
  return vim.api.nvim_get_current_win() == Panel.win(self)
end

function M:show()
  self:start()
  if not self:is_running() then
    return
  end
  Panel.show(self, false)
  return self
end

function M:hide()
  Panel.hide(self)
  return self
end

function M:detach()
  return self
end

function M:close()
  if self.closed then
    return self
  end
  local Perf = require("sidekick.cli.perf")
  local function run()
    return M.close_impl(self)
  end
  return Perf.timed("terminal.close " .. self.id, run)
end

function M:close_impl()
  if self.closed then
    return self
  end
  self.closed = true

  M.terminals[self.id] = nil
  if vim.tbl_isempty(M.terminals) then
    require("sidekick.cli.watch").disable()
  end
  Session.detach(self)
  if self.timer and not self.timer:is_closing() then
    self.timer:stop()
    self.timer:close()
    self.timer = nil
  end
  if self.output_timer and not self.output_timer:is_closing() then
    self.output_timer:stop()
    self.output_timer:close()
    self.output_timer = nil
  end
  self._sidekick_output_scheduled = false
  self._sidekick_send_scheduled = false
  Activity.close(self)
  Panel.remove(self.id)
  if not self.parent and not self.mux_backend then
    Util.del_state(self.sid)
  end
  if self.id ~= self.sid then
    Util.del_state(self.id)
  end
  if self:is_running() then
    vim.fn.jobstop(self.job)
    self.job = nil
  end
  if self.buf and vim.api.nvim_buf_is_valid(self.buf) then
    vim.api.nvim_buf_delete(self.buf, { force = true })
    self.buf = nil
  end
  if self.scrollback then
    if self.scrollback.buf and vim.api.nvim_buf_is_valid(self.scrollback.buf) then
      pcall(vim.api.nvim_buf_delete, self.scrollback.buf, { force = true })
    end
    self.scrollback.buf = nil
  end
  pcall(vim.api.nvim_clear_autocmds, { group = self.group })
  pcall(vim.api.nvim_del_augroup_by_id, self.group)
  return self
end

function M:toggle()
  if self:is_open() then
    self:hide()
  else
    self:show()
  end
  return self
end

function M:is_open()
  return Panel.win(self) ~= nil
end

---@param input string
function M:send(input)
  self:show()
  if not self:is_running() then
    return
  end
  if input:find("[\r\n]") then
    Activity.input(self, input)
  elseif input:find("%S") then
    self._sidekick_pending_text = true
  end
  table.insert(self.send_queue, input)
  self:_schedule_send(0)
end

function M:submit()
  if not self:is_running() then
    return
  end
  self:send("\r") -- Updated to use the send method
end

---@param buf? integer
function M:keys(buf)
  buf = buf or self.buf
  local Actions = require("sidekick.cli.actions")
  ---@type table<string, sidekick.cli.Keymap|false>
  local keys = vim.tbl_extend("force", {}, self.opts.keys, self.tool.keys or {})
  for name, km in pairs(keys) do
    if type(km) == "table" then
      local lhs, rhs = km[1], km[2] or name
      ---@type sidekick.cli.Action?
      local action = type(rhs) == "function" and rhs or nil
      if type(rhs) == "string" then
        action = Actions[rhs] -- global actions
          or M[rhs] -- terminal methods
            and function()
              M[rhs](self)
            end
          or (vim.fn.exists(":" .. rhs) > 0 and function()
            vim.cmd[rhs]()
          end)
          or rhs
      end

      if not lhs then
        Util.error(("No lhs for keymap `%s`"):format(name))
      elseif not action then
        Util.error(("No action for keymap `%s`: %s"):format(name, tostring(rhs)))
      else
        local mode = km.mode or "t"
        mode = type(mode) == "table" and table.concat(mode, "") or mode --[[@as string]]
        mode = vim.split(mode, "", { plain = true })
        local rhs_name = type(km[2]) == "string" and km[2] or name
        -- Forward keys to a nested terminal editor (like the agent's $EDITOR)
        -- instead of running the sidekick action. `hide` stays mapped as an
        -- escape hatch; <C-\><C-n> is built-in and always works.
        local passthrough = type(action) == "function" and rhs_name ~= "hide" and vim.list_contains(mode, "t")
        local km_opts = vim.deepcopy(km) ---@type vim.keymap.set.Opts
        ---@diagnostic disable-next-line: inject-field, no-unknown
        km_opts.mode, km_opts[1], km_opts[2] = nil, nil, nil
        km_opts.silent = km_opts.silent ~= false
        km_opts.buffer = buf
        km_opts.desc = km_opts.desc or ("Sidekick: %s"):format(name:gsub("^%l", string.upper))
        vim.keymap.set(mode, lhs, type(action) == "string" and action or function()
          if passthrough and vim.fn.mode() == "t" and self:editor_active() then
            if km.expr then
              return lhs
            end
            vim.api.nvim_feedkeys(vim.keycode(lhs), "n", false)
            return
          end
          return action(self)
        end, km_opts)
      end
    end
  end
end

function M:is_float()
  return Panel.layout() == "float"
end

return M
