local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Util = require("sidekick.util")

---@class sidekick.cli.Scrollback
---@field terminal {value?:sidekick.cli.Terminal}|fun():sidekick.cli.Terminal?
---@field buf? number
---@field closing? boolean
---@field term_buf? number
---@field cursor? sidekick.Pos
local M = {}
M.__index = M

---@type table<string, sidekick.cli.Scrollback?>
M.scrollbacks = setmetatable({}, {
  __mode = "v", -- weak values
})

-- Interval for refreshing an open scrollback snapshot with new agent output.
local REFRESH_INTERVAL = 400

---@type uv.uv_timer_t?
local refresh_timer

local function any_open()
  for _, sb in pairs(M.scrollbacks) do
    if sb and sb:is_open() then
      return true
    end
  end
  return false
end

local function ensure_timer()
  if refresh_timer or not any_open() then
    return
  end
  refresh_timer = assert(vim.uv.new_timer())
  refresh_timer:start(
    REFRESH_INTERVAL,
    REFRESH_INTERVAL,
    vim.schedule_wrap(function()
      if not any_open() then
        if refresh_timer and not refresh_timer:is_closing() then
          refresh_timer:stop()
          refresh_timer:close()
        end
        refresh_timer = nil
        return
      end
      for _, sb in pairs(M.scrollbacks) do
        if sb and sb:is_open() then
          sb:refresh()
        end
      end
    end)
  )
end

--- Whether the mouse position is on a window's chrome rather than its text
--- area. The winbar row of a panel window holds the session tabs: replacing
--- the buffer mid-click would swallow the click before its winbar handler
--- runs, so a first click in terminal mode never switched tabs.
function M.is_window_chrome(winid, winrow)
  return winid ~= 0 and vim.api.nvim_win_is_valid(winid) and vim.wo[winid].winbar ~= "" and winrow == 1
end

local MOUSE_SCROLL_UP = vim.keycode("<ScrollWheelUp>")
local MOUSE_SCROLL_DOWN = vim.keycode("<ScrollWheelDown>")
local MOUSE_CLICK = vim.keycode("<LeftMouse>")

-- Changing the local scrollback option forces the open terminal buffer to redraw.
-- Without it, the copied mux output can briefly flicker.
---@param buf integer
local function refresh_terminal_buffer(buf)
  vim.bo[buf].scrollback = 9999
  vim.bo[buf].scrollback = 9998
end

-- track mouse scrolling
vim.on_key(function(key, typed)
  key = typed or key
  if key ~= MOUSE_SCROLL_UP and key ~= MOUSE_SCROLL_DOWN and key ~= MOUSE_CLICK then
    return
  end
  local info = vim.fn.getmousepos()
  if M.is_window_chrome(info.winid, info.winrow) then
    return
  end
  local session_id = vim.w[info.winid].sidekick_session_id
  local sb = session_id and M.scrollbacks[session_id]
  if sb then
    -- When clicking from another window, let WinEnter restore terminal mode
    -- instead of immediately opening scrollback.
    if key == MOUSE_CLICK and not sb:is_focused() then
      return
    end
    sb:update({ open = true, win_pos = key == MOUSE_CLICK and { info.screenrow, info.screencol } or nil })
  end
end)

---@param terminal sidekick.cli.Terminal
function M.is_enabled(terminal)
  if terminal.tool and terminal.tool.native_scroll then
    return false
  end
  if terminal.parent and terminal.parent.dump ~= nil then
    return true
  end
  if Config.cli.scrollback == false then
    return false
  end
  if type(Config.cli.scrollback) == "table" and Config.cli.scrollback.enabled == false then
    return false
  end
  return true
end

---@param terminal sidekick.cli.Terminal
function M.new(terminal)
  if not M.is_enabled(terminal) then
    return
  end

  local self = setmetatable({}, M)
  self.terminal = Util.ref(terminal)

  vim.api.nvim_create_autocmd({ "TermClose" }, {
    group = terminal.group,
    callback = function(ev)
      -- this will trigger a TermLeave, so update the current term_buf
      self.term_buf = ev.buf
    end,
  })

  vim.api.nvim_create_autocmd({ "TermEnter" }, {
    group = terminal.group,
    callback = function()
      self.term_buf = vim.api.nvim_get_current_buf()
      self:update({ reason = "TermEnter" })
    end,
  })

  vim.api.nvim_create_autocmd({ "TermLeave" }, {
    group = terminal.group,
    callback = function()
      vim.schedule(function()
        self:update({ reason = "TermLeave" })
        self.term_buf = nil
      end)
    end,
  })

  vim.api.nvim_create_autocmd({ "WinEnter" }, {
    group = terminal.group,
    callback = function()
      vim.defer_fn(function()
        self:update({ reason = "WinEnter" })
      end, 50)
    end,
  })

  M.scrollbacks[terminal.id] = self
  return self
end

-- Check if the scrollback buffer is open in the terminal window
function M:is_open()
  local terminal = self.terminal()
  if not (terminal and terminal:is_open() and self.buf and vim.api.nvim_buf_is_valid(self.buf)) then
    return false
  end
  local win = terminal:window()
  return win and vim.api.nvim_win_get_buf(win) == self.buf or false
end

function M:is_focused()
  local terminal = self.terminal()
  return terminal and terminal:is_focused()
end

---@param win_pos? sidekick.Pos
---@param text? string prefetched dump, used by refresh() to stay async
function M:open(win_pos, text)
  local terminal = self.terminal()
  local win = terminal and terminal:window()
  if not (terminal and win) then
    return
  end

  self.cursor = vim.api.nvim_win_get_cursor(win)

  text = text
    or (terminal.dump and terminal:dump())
    or (terminal.parent and terminal.parent.dump and terminal.parent:dump())
    or nil
  if not text then
    return self:scroll(win_pos)
  end
  terminal.normal_mode = true

  -- proper scrollback support
  text = text:gsub("\n$", "")
  self.fed = text
  self.buf = vim.api.nvim_create_buf(false, true)
  terminal:bo(self.buf)
  vim.bo[self.buf].bufhidden = "wipe"
  Panel.set_buf(win, self.buf)

  local term = vim.api.nvim_open_term(self.buf, {})
  terminal:keys(self.buf)

  vim.api.nvim_chan_send(term, text)

  refresh_terminal_buffer(self.buf)

  self:scroll(win_pos)
  ensure_timer()
end

--- Re-render the snapshot when the agent produced new output. Appends and
--- spinner rewrites are reflected while the user reads history; the viewport
--- is only moved when the user was already following the bottom.
function M:refresh()
  if self._refreshing or not self:is_open() or self.closing then
    return
  end
  -- don't yank the buffer away mid visual selection or command-line edit
  local mode = vim.fn.mode(true)
  if mode:find("^[vV]") or mode:find("^c") then
    return
  end
  local terminal = self.terminal()
  if not (terminal and terminal:is_open()) then
    return
  end
  if terminal.editor_active and terminal:editor_active() then
    return
  end
  if type(terminal.dump_async) ~= "function" then
    return
  end
  self._refreshing = true
  terminal:dump_async(function(out)
    self._refreshing = false
    if not (out and self:is_open()) then
      return
    end
    out = out:gsub("\n$", "")
    if out == self.fed then
      return
    end
    local win = terminal:window()
    local buf = self.buf
    if not (win and buf and vim.api.nvim_buf_is_valid(buf)) then
      return
    end
    local view, at_bottom
    pcall(vim.api.nvim_win_call, win, function()
      view = vim.fn.winsaveview()
      local height = vim.api.nvim_win_get_height(win)
      at_bottom = view.topline + height - 1 >= vim.api.nvim_buf_line_count(buf)
    end)
    self:open(nil, out)
    if view and not at_bottom and self:is_open() then
      pcall(vim.api.nvim_win_call, win, function()
        local count = vim.api.nvim_buf_line_count(self.buf)
        view.lnum = math.min(view.lnum, count)
        view.topline = math.min(view.topline, count)
        vim.fn.winrestview(view)
      end)
    end
  end)
end

function M:close()
  local terminal = self.terminal()
  local win = terminal and terminal:window()
  if not (terminal and win) then
    return
  end
  if vim.fn.mode() == "t" then
    -- switch to normal mode first
    vim.cmd.stopinsert()
  end
  if terminal:buf_valid() then
    Panel.set_buf(win, terminal.buf)
    terminal:wo()
  end
  if terminal then
    terminal.normal_mode = false
  end
end

---@param msg string
---@param reason? string
function M:debug(msg, reason)
  if not Config.debug then
    return
  end
  Util.debug(msg, {
    reason = reason,
    mode = vim.fn.mode(true),
    is_focused = self:is_focused(),
    is_open = self:is_open(),
  })
end

---@param opts? { open?:boolean, win_pos?:sidekick.Pos, reason?:string }
function M:update(opts)
  opts = opts or {}

  local terminal = self.terminal()
  if not (terminal and terminal:is_open()) then
    return
  end

  local mode = vim.fn.mode(true)
  local is_open = self:is_open()
  local is_focused = self:is_focused()

  if is_open then
    if mode == "t" and is_focused then
      self:debug("closing", opts.reason)
      -- terminal mode in the scrollback buffer: close it
      self.closing = true -- prevent TermLeave from reopening
      vim.cmd.stopinsert()
      vim.schedule(function()
        self:close()
        vim.cmd.startinsert()
        vim.schedule(function()
          self:debug("closed", opts.reason)
          self.closing = false
        end)
      end)
    end
  elseif not self.closing then
    -- A nested terminal editor (like the agent's $EDITOR) has its own
    -- scrollback; showing a stale snapshot would hide it.
    local editor_active = terminal.editor_active and terminal:editor_active()
    if mode == "nt" and is_focused then
      if self.term_buf and self.term_buf ~= terminal.buf then
        -- we were in terminal mode and another terminal left terminal mode
        -- so re-enter terminal mode
        self:debug("re-entering terminal mode", opts.reason)
        vim.cmd.startinsert()
        return
      end
      if not editor_active then
        -- normal mode in the terminal buffer: open the scrollback
        self:debug("opening", opts.reason)
        self:open(opts.win_pos)
      end
    elseif opts.open and not editor_active then
      -- explicitly requested to open the scrollback (mouse events)
      self:debug("open_request", opts.reason)
      self:open(opts.win_pos)
    end
  end
end

---@param win_pos? sidekick.Pos
function M:scroll(win_pos)
  local terminal = self.terminal()
  if not terminal then
    return
  end

  -- NOTE: win_pos is automatically handled, since we replace the buffer before
  -- the mouse event is processed

  local buf = self.buf or terminal.buf
  local win = terminal:window()
  if not (buf and vim.api.nvim_buf_is_valid(buf) and win) then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local lnum = #lines
  local col = 0
  while lnum > 1 and not lines[lnum]:find("%S") do
    lnum = lnum - 1
  end
  local height = vim.api.nvim_win_get_height(win)
  local topline = math.max(1, #lines - height + 1) -- scroll to bottom
  lnum = math.min(math.max(topline, lnum), topline + height - 1)
  col = math.min(math.max(0, col), #lines[lnum] + 1)
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({
      topline = topline,
      lnum = lnum, -- cursor to last non-blank line
      col = col, -- cursor to first column
    })
  end)
end

return M
