local Config = require("sidekick.config")
local Rpc = require("sidekick.cli.rpc")
local Session = require("sidekick.cli.session")
local Util = require("sidekick.util")
local Workspace = require("sidekick.cli.workspace")
local M = {}

local function compact(s)
  if type(s) ~= "string" then
    return ""
  end
  return vim.trim((s or ""):gsub("%s+", " "))
end

function M.items(opts, remote)
  local cwd, matches = Workspace.scope(opts)
  local items, seen = {}, {}
  local function add(kind, s, id, tool)
    if not matches(s.cwd) then
      return
    end
    local conv = type(s.conversation) == "table" and s.conversation.id
    local key = conv and (tool .. "\0" .. conv) or id
    if seen[key] or seen[id] then
      return
    end
    seen[key] = true
    seen[id] = true
    local dir = vim.fn.fnamemodify(s.cwd, ":~")
    local title = compact(s.title)
    if title == "" then
      title = conv or id
    end
    local stamp = s.last_activity_unix_ms and math.floor(s.last_activity_unix_ms / 1000) or s._mtime
    local date = stamp and os.date("%m-%d %H:%M", stamp) or ""
    local preview = compact(s.last_reply_preview or s.status_text or s.status)
    local item = {
      kind = kind,
      buf = s.buf,
      record = s._history and s or nil,
      session = kind == "App" and s or nil,
      id = id,
      tool = tool,
      title = title,
      dir = dir,
      date = date,
      preview = preview,
      stamp = stamp or 0,
      text = table.concat({ kind, tool, title, dir, date, id, preview }, "  "),
      current = Session.cwd(s) == cwd,
    }
    table.insert(items, item)
  end
  for _, s in ipairs(remote or {}) do
    add("App", s, s.id, s.tool)
  end
  for _, t in pairs(require("sidekick.cli.terminal").terminals) do
    if not t.closed then
      add("Neovim", t, t.sid or t.id, t.tool.name)
    end
  end
  local ok, live = pcall(Session.sessions)
  if ok then
    for _, s in ipairs(live) do
      if s.backend ~= "terminal" then
        add("Detached", s, s.sid or s.id, s.tool.name)
      end
    end
  else
    Util.warn(tostring(live))
  end
  for _, s in ipairs(Workspace.candidates(opts)) do
    add(s._runtime_active and "App" or "History", s, s._runtime_sid or s.key, s.tool)
  end
  table.sort(items, function(a, b)
    if a.current ~= b.current then
      return a.current
    end
    if a.dir ~= b.dir then
      return a.dir < b.dir
    end
    if a.stamp ~= b.stamp then
      return a.stamp > b.stamp
    end
    return a.text < b.text
  end)
  return items
end

function M.open(items)
  local discovered
  local keys, history = {}, {}
  for _, item in ipairs(items) do
    if item.kind == "History" then
      keys[item.id] = true
      if item.record then
        table.insert(history, item.record)
      end
    elseif item.kind == "App" then
      local res = Rpc.open(vim.tbl_extend("force", item.session, { id = item.id }))
      if not res.ok then
        Util.warn(res.error)
      end
    else
      if item.kind == "Detached" and not discovered then
        local ok, result = pcall(Session.sessions, { refresh = true })
        if not ok then
          return Util.warn(tostring(result))
        end
        discovered = result
      end
      require("sidekick.cli").attach({ id = item.id, discovered = discovered })
    end
  end
  if next(keys) then
    Workspace.start_restore({ scope = "all", keys = keys, history = history })
  end
end

function M.pick(opts)
  opts = opts or {}
  local origin = vim.api.nvim_get_current_tabpage()
  opts = vim.tbl_extend("force", { cwd = Session.cwd({}), scope = opts.cwd and "cwd" or "all" }, opts)
  Rpc.request({ cmd = "rpc_list" }, function(res)
    if origin ~= vim.api.nvim_get_current_tabpage() then
      return
    end
    local items = M.items(opts, res and res.sessions)
    if #items == 0 then
      return Util.info("No matching Sidekick sessions")
    end
    local ok, Snacks = pcall(require, "snacks")
    if Config.cli.agent_picker.provider == "native" or not (ok and Snacks.picker and Snacks.picker.pick) then
      return vim.ui.select(items, {
        prompt = "Sidekick · Sessions",
        format_item = function(i)
          return table.concat({ i.kind, i.tool, i.title, i.dir, i.date }, "  ")
        end,
      }, function(item)
        if item then
          M.open({ item })
        end
      end)
    end
    Snacks.picker.pick({
      source = "sidekick_sessions",
      title = "Sidekick · Sessions",
      items = items,
      format = function(i)
        return {
          { ("%-9s "):format(i.kind), i.kind == "History" and "Comment" or "DiagnosticInfo" },
          { i.tool .. "  ", "Type" },
          { i.title, "Title" },
          { "  " .. i.dir .. "  " .. i.date, "Comment" },
        }
      end,
      preview = function(ctx)
        local i = ctx.item
        local lines = { i.title, "", i.tool .. " · " .. i.kind, i.dir, i.id, i.date, "", i.preview }
        if i.buf and vim.api.nvim_buf_is_valid(i.buf) then
          local count = vim.api.nvim_buf_line_count(i.buf)
          vim.list_extend(lines, vim.api.nvim_buf_get_lines(i.buf, math.max(0, count - 16), -1, false))
        end
        ctx.preview:set_lines(lines)
        vim.wo[ctx.preview.win.win].wrap = true
      end,
      confirm = function(picker, item)
        local selected = picker:selected({ fallback = true })
        picker:close()
        if item then
          vim.schedule(function()
            M.open(#selected > 0 and selected or { item })
          end)
        end
      end,
    })
  end)
end

-- Provider history can require a disk scan. Only fetch it on explicit demand.
function M.history(opts)
  opts = opts or {}
  local cwd = Session.cwd(opts)
  local origin = vim.api.nvim_get_current_tabpage()
  Rpc.request({ cmd = "history", cwd = cwd, limit = 100 }, function(reply, err)
    if origin ~= vim.api.nvim_get_current_tabpage() then
      return
    end
    if not reply then
      return Util.warn(err)
    end
    local history = {}
    for _, h in ipairs(reply.history or {}) do
      local conv = h.conversation
      if h.tool and h.cwd and conv and conv.id and conv.resumable and not h.session_id then
        local instance = Session.instance(h.tool .. ":" .. conv.id)
        table.insert(history, {
          key = Session.sid({ tool = h.tool, cwd = h.cwd, instance_id = instance }),
          instance_id = instance,
          tool = h.tool,
          cwd = h.cwd,
          backend = Config.cli.mux.enabled and Config.cli.mux.backend or "terminal",
          title = h.title,
          conversation = conv,
          _history = true,
          _remote = true,
          last_reply_preview = h.preview,
          last_activity_unix_ms = h.updated_unix_ms,
        })
      end
    end
    M.pick({ cwd = cwd, history = history })
  end)
end

function M.directories()
  local counts = {}
  for _, s in ipairs(Workspace.candidates({ scope = "all" })) do
    counts[s.cwd] = (counts[s.cwd] or 0) + 1
  end
  local dirs = vim.tbl_keys(counts)
  table.sort(dirs)
  vim.ui.select(dirs, {
    prompt = "Sidekick · Workspaces",
    format_item = function(d)
      return ("%s  (%d)"):format(vim.fn.fnamemodify(d, ":~"), counts[d])
    end,
  }, function(d)
    if d then
      M.pick({ cwd = d })
    end
  end)
end
return M
