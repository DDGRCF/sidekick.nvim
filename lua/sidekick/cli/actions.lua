local Config = require("sidekick.config")

---@alias sidekick.cli.Action fun(terminal: sidekick.cli.Terminal):string?
---@type table<string, sidekick.cli.Action>
local M = {}

local function panel()
  return require("sidekick.cli.panel")
end

function M.prompt(t)
  vim.cmd.stopinsert() -- needed, since otherwise Neovim will do this

  vim.schedule(function()
    local Cli = require("sidekick.cli")
    Cli.prompt(function(prompt)
      vim.schedule(function()
        vim.cmd.startinsert()
      end)
      if prompt then
        Cli.title(t, prompt)
        t:send(prompt .. "\n")
      end
    end)
  end)
end

function M.insert_cr()
  vim.schedule(function()
    vim.cmd.startinsert() -- needed, since otherwise Neovim will do this
    vim.api.nvim_input("<cr>")
  end)
end

---@param source string
---@param t sidekick.cli.Terminal
local function picker(source, t)
  vim.cmd.stopinsert()
  vim.schedule(function()
    require("sidekick.cli.picker").open(source, { filter = { session = t.id } }, {
      on_show = function()
        t.normal_mode = false
      end,
    })
  end)
end

function M.files(t)
  picker("files", t)
end

function M.buffers(t)
  picker("buffers", t)
end

---@param t sidekick.cli.Terminal
function M.fork(t)
  vim.cmd.stopinsert()
  vim.schedule(function()
    require("sidekick.cli").fork({ source = t, focus = true })
  end)
end

---@param t sidekick.cli.Terminal
function M.reference(t)
  vim.cmd.stopinsert()
  vim.schedule(function()
    require("sidekick.cli").reference({ target = t, focus = true })
  end)
end

function M.prev()
  panel().cycle(-1)
end

function M.next()
  panel().cycle(1)
end

function M.move_prev()
  panel().reorder(-1)
end

function M.move_next()
  panel().reorder(1)
end

function M.pick()
  panel().pick()
end

function M.previous()
  panel().previous()
end

function M.pin()
  panel().pin()
end

function M.close_current()
  panel().close()
end

function M.close_unpinned(t)
  panel().close_many("unpinned", t and t.id or nil)
end

function M.close_others(t)
  panel().close_many("others", t and t.id or nil)
end

function M.close_left(t)
  panel().close_many("left", t and t.id or nil)
end

function M.close_right(t)
  panel().close_many("right", t and t.id or nil)
end

function M.close_invisible()
  panel().close_many("invisible")
end

function M.close_panel()
  panel().close_panel()
end

function M.panel_narrow()
  panel().adjust(-2, 0)
end

function M.panel_widen()
  panel().adjust(2, 0)
end

function M.panel_shorter()
  panel().adjust(0, -1)
end

function M.panel_taller()
  panel().adjust(0, 1)
end

function M.panel_zoom()
  panel().toggle_zoom()
end

---@param dir "h"|"j"|"k"|"l"
local function nav(dir)
  ---@type sidekick.cli.Action
  return function(terminal)
    local at_edge = vim.fn.winnr() == vim.fn.winnr(dir)
    if at_edge or terminal:is_float() then
      return ("<c-%s>"):format(dir)
    end
    vim.schedule(function()
      (Config.cli.win.nav or vim.cmd.wincmd)(dir)
    end)
  end
end

M.nav_left = nav("h")
M.nav_down = nav("j")
M.nav_up = nav("k")
M.nav_right = nav("l")

--- Scroll the agent window without moving the cursor. Works from terminal mode
--- by leaving it first; the normal-mode buffer (or scrollback snapshot) keeps
--- the history.
---@param t sidekick.cli.Terminal
---@param delta integer positive scrolls down
local function scroll(t, delta)
  -- Mux-backed terminals scroll through the mux's own layer: the scrollback
  -- lives in the multiplexer rather than the nvim buffer (zellij/tmux render
  -- in the alternate screen), so buffer scrolling cannot reach it. This also
  -- covers agents that scroll natively — no terminal-mode exit needed.
  local dlog = require("sidekick.cli.scroll_debug")
  local parent = t.parent
  local dir = delta < 0 and "up" or "down"
  dlog.log(
    ("scroll %s tool=%s mode=%s parent=%s native=%s"):format(
      dir,
      t.tool and t.tool.name or "?",
      vim.fn.mode(true),
      parent and parent.backend or "none",
      t.tool and tostring(t.tool.native_scroll) or "?"
    )
  )
  -- Agents that scroll natively live in the alternate screen, where no mux
  -- scrollback exists by definition — the only way to scroll them is feeding
  -- synthetic wheel input they can act on. Inline-rendered agents keep real
  -- scrollback in the multiplexer, scrolled through the mux's own layer.
  if parent then
    if t.tool and t.tool.native_scroll and type(parent.scroll_input) == "function" then
      local ok = parent:scroll_input(dir, math.abs(delta))
      dlog.log(("  scroll_input(%s,%d)=%s"):format(dir, math.abs(delta), tostring(ok)))
      if ok then
        return
      end
    end
    if type(parent.scroll) == "function" then
      local ok = parent:scroll(dir)
      dlog.log(("  scroll(%s)=%s"):format(dir, tostring(ok)))
      if ok then
        return
      end
    end
  else
    dlog.log("  no parent — buffer fallback")
  end
  if vim.fn.mode(true) == "t" then
    vim.cmd.stopinsert()
  end
  vim.schedule(function()
    local win = t:window()
    if not (win and vim.api.nvim_win_is_valid(win)) then
      return
    end
    -- Open the scrollback snapshot first so the relative scroll below is not
    -- undone when the TermLeave handler snapshots the live terminal.
    local sb = t.scrollback
    if sb and not sb:is_open() and not (t.editor_active and t:editor_active()) then
      sb:open()
    end
    -- <C-y>/<C-e> scroll and pull the cursor along when needed, unlike
    -- winrestview({topline=...}), which Neovim reverts to keep the
    -- cursor visible.
    vim.api.nvim_win_call(win, function()
      local keys = math.abs(delta) .. (delta < 0 and "\25" or "\5")
      vim.cmd.normal({ args = { keys }, bang = true })
    end)
  end)
end

---@param t sidekick.cli.Terminal
function M.scroll_up(t)
  scroll(t, -3)
end

---@param t sidekick.cli.Terminal
function M.scroll_down(t)
  scroll(t, 3)
end

return M
