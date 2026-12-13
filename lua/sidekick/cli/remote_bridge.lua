local Config = require("sidekick.config")
local Panel = require("sidekick.cli.panel")
local Resume = require("sidekick.cli.resume")
local Session = require("sidekick.cli.session")
local State = require("sidekick.cli.state")
local Util = require("sidekick.util")

local M = { did_setup = false }

M._opening = {} ---@type table<string,{started:number,session?:sidekick.cli.Session}>
M._last_register_ms = 0

local SEVERITY_NAMES = {
  [vim.diagnostic.severity.ERROR] = "error",
  [vim.diagnostic.severity.WARN] = "warn",
  [vim.diagnostic.severity.INFO] = "info",
  [vim.diagnostic.severity.HINT] = "hint",
}

---@param pid any
---@return boolean
local function pid_alive(pid)
  if type(pid) ~= "number" or pid <= 0 then
    return false
  end
  local killed, _, err_name = vim.uv.kill(pid, 0)
  return killed == 0 or err_name == "EPERM"
end

---@return boolean
function M.register_server()
  local srv = vim.v.servername
  if type(srv) ~= "string" or srv == "" then
    return false
  end
  local map = Util.get_state("nvim-servers")
  if type(map) ~= "table" or vim.islist(map) then
    map = {}
  end
  for k, rec in pairs(map) do
    if type(rec) ~= "table" or not pid_alive(rec.pid) or type(rec.server) ~= "string" or rec.server == "" then
      map[k] = nil
    end
  end
  map[srv] = {
    server = srv,
    cwd = Session.cwd(),
    pid = vim.fn.getpid(),
    updated_at = os.time(),
  }
  return Util.set_state("nvim-servers", map) == true
end

---@return boolean
function M.unregister_server()
  local srv = vim.v.servername
  if type(srv) ~= "string" or srv == "" then
    return false
  end
  local map = Util.get_state("nvim-servers")
  if type(map) ~= "table" or vim.islist(map) then
    return false
  end
  map[srv] = nil
  return Util.set_state("nvim-servers", map) == true
end

function M.setup()
  if M.did_setup or vim.g.sidekick_disable_remote_bridge then
    return
  end
  M.did_setup = true
  local group = vim.api.nvim_create_augroup("sidekick_remote_bridge", { clear = true })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      pcall(M.register_server)
    end,
  })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      local now = vim.uv.now()
      if now - (M._last_register_ms or 0) < 2000 then
        return
      end
      M._last_register_ms = now
      pcall(M.register_server)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      pcall(M.unregister_server)
    end,
  })
  M._last_register_ms = vim.uv.now()
  pcall(M.register_server)
end

---@param path string
---@param root string
---@return boolean
local function in_cwd(path, root)
  if root == "" then
    return true
  end
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

---@param path string
---@param root string
---@return string
local function rel_path(path, root)
  local norm = vim.fs.normalize(path)
  if root ~= "" and norm == root then
    return "."
  end
  if root ~= "" and norm:sub(1, #root + 1) == root .. "/" then
    return norm:sub(#root + 2)
  end
  return vim.fn.fnamemodify(norm, ":~")
end

---@param cwd? string
---@return table
function M.snapshot(cwd)
  local target_cwd = (type(cwd) == "string" and cwd ~= "") and Session.cwd({ cwd = cwd }) or Session.cwd()
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_win = 0
  local cur_name = vim.api.nvim_buf_is_valid(cur_buf) and vim.api.nvim_buf_get_name(cur_buf) or ""
  if cur_name == "" or vim.bo[cur_buf].buftype ~= "" then
    local fb_win, fb_buf = nil, nil
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) then
        local b = vim.api.nvim_win_get_buf(win)
        if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == "" then
          local bname = vim.api.nvim_buf_get_name(b)
          if bname ~= "" then
            if in_cwd(vim.fs.normalize(bname), target_cwd) then
              cur_win = win
              cur_buf = b
              cur_name = bname
              break
            elseif not fb_win then
              fb_win = win
              fb_buf = b
            end
          end
        end
      end
    end
    if (cur_name == "" or vim.bo[cur_buf].buftype ~= "") and fb_win then
      cur_win = fb_win
      cur_buf = fb_buf
      cur_name = vim.api.nvim_buf_get_name(fb_buf)
    end
  end
  local cur_file = ""
  local cur_line = 0
  local cur_col = 0
  if cur_name ~= "" and vim.bo[cur_buf].buftype == "" then
    cur_file = rel_path(cur_name, target_cwd)
    local ok, pos = pcall(vim.api.nvim_win_get_cursor, cur_win)
    if ok and type(pos) == "table" then
      cur_line = pos[1] or 0
      cur_col = (pos[2] or 0) + 1
    end
  end

  local open_buffers = {}
  local seen_bufs = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" then
        local norm = vim.fs.normalize(name)
        if in_cwd(norm, target_cwd) or b == cur_buf then
          local rel = rel_path(norm, target_cwd)
          if not seen_bufs[rel] then
            seen_bufs[rel] = true
            open_buffers[#open_buffers + 1] = rel
            if #open_buffers >= 20 then
              break
            end
          end
        end
      end
    end
  end

  local diags = {}
  for _, d in ipairs(vim.diagnostic.get()) do
    if d.bufnr and vim.api.nvim_buf_is_valid(d.bufnr) then
      local bname = vim.api.nvim_buf_get_name(d.bufnr)
      if bname ~= "" then
        local norm = vim.fs.normalize(bname)
        if in_cwd(norm, target_cwd) or d.bufnr == cur_buf then
          local sev = tonumber(d.severity) or vim.diagnostic.severity.INFO
          diags[#diags + 1] = {
            _sev = sev,
            file = rel_path(norm, target_cwd),
            line = (d.lnum or 0) + 1,
            col = (d.col or 0) + 1,
            severity = SEVERITY_NAMES[sev] or "info",
            message = tostring(d.message or ""),
            source = tostring(d.source or ""),
          }
        end
      end
    end
  end
  table.sort(diags, function(a, b)
    if a._sev ~= b._sev then
      return a._sev < b._sev
    end
    if a.file ~= b.file then
      return a.file < b.file
    end
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.col < b.col
  end)
  while #diags > 50 do
    table.remove(diags)
  end
  for _, d in ipairs(diags) do
    d._sev = nil
  end

  return {
    server = vim.v.servername or "",
    cwd = target_cwd,
    file = cur_file,
    line = cur_line,
    col = cur_col,
    open_buffers = open_buffers,
    diagnostics = diags,
  }
end

---@param sess sidekick.cli.Session
local function focus_existing_tab(sess)
  if type(Panel.panels) ~= "table" or not sess then
    return
  end
  local ids = {}
  if sess.id then
    ids[sess.id] = true
  end
  if sess.parent and sess.parent.id then
    ids[sess.parent.id] = true
  end
  if next(ids) == nil then
    return
  end
  local cur_tab = vim.api.nvim_get_current_tabpage()
  for tab, p in pairs(Panel.panels) do
    if tab ~= cur_tab and vim.api.nvim_tabpage_is_valid(tab) and type(p.order) == "table" then
      for _, id in ipairs(p.order) do
        if ids[id] then
          pcall(vim.api.nvim_set_current_tabpage, tab)
          return
        end
      end
    end
  end
end

-- The original writer still owns its lock during the capability check.
function M.can_resume(opts)
  local tool = Config.tools()[opts.tool]
  local saved = {
    tool = opts.tool,
    cwd = opts.cwd,
    conversation = {
      id = opts.conversation_id,
      provider = opts.tool,
      resumable = true,
    },
  }
  if
    not tool
    or vim.fn.executable(tool.cmd[1]) ~= 1
    or vim.fn.isdirectory(opts.cwd) ~= 1
    or not Resume.command(tool, saved)
  then
    return { ok = false, error = "Exact resume unavailable" }
  end
  return { ok = true }
end

---@param opts? {tool?:string,cwd?:string,conversation_id?:string,sid?:string,title?:string,focus?:boolean}
---@return table
function M.open_conversation(opts)
  opts = type(opts) == "table" and opts or {}
  local tool_name = type(opts.tool) == "string" and opts.tool or ""
  if tool_name == "" then
    return { ok = false, error = "missing tool" }
  end
  local ok_tool, tool = pcall(Config.get_tool, tool_name)
  if not ok_tool or not tool or type(tool.cmd) ~= "table" or #tool.cmd == 0 then
    return { ok = false, error = "unknown tool: " .. tool_name }
  end
  local cwd = Session.cwd({ cwd = (type(opts.cwd) == "string" and opts.cwd ~= "") and opts.cwd or nil })
  local conv_id = type(opts.conversation_id) == "string" and opts.conversation_id or ""
  local mode = conv_id ~= "" and "resume" or "show"
  -- Keep the user's current editor window / floating popup intact by default unless
  -- focus is explicitly requested; the Sidekick panel still opens and activates the tab.
  local should_focus = opts.focus == true

  local function attach(session, action)
    local ok, err = pcall(function()
      focus_existing_tab(session)
      local state = State.attach(State.get_state(session), { show = true, focus = should_focus, cwd = cwd })
      local live = state and (state.terminal or state.session)
      if not live or live.closed or not live:is_running() then
        if state and state.terminal and not state.terminal.closed then
          state.terminal:close()
        end
        error("Terminal is not running")
      end
      local conversation = live.conversation or Session.logical(live).conversation
      if conv_id ~= "" and (not conversation or conversation.id ~= conv_id) then
        error("Attached conversation changed")
      end
      return live
    end)
    if not ok then
      return { ok = false, error = tostring(err) }
    end
    return { ok = true, mode = action, cwd = cwd }, err
  end

  if conv_id ~= "" then
    local opening_key = tool.name .. "\0" .. conv_id
    local opening = M._opening[opening_key]
    if opening then
      if not opening.session then
        return { ok = false, error = "Conversation is still opening" }
      end
      local result = attach(opening.session, "reuse")
      if not result.ok then
        M._opening[opening_key] = nil
      end
      return result
    end

    local function conv_matches(sess)
      if not sess then
        return false
      end
      local scid = sess.conversation and sess.conversation.id
      if scid == conv_id then
        return true
      end
      if scid == nil then
        local live = Resume.capture(sess)
        scid = live and live.id or nil
        if scid == conv_id then
          pcall(Session.set_conversation, sess, live)
          return true
        end
      end
      return false
    end

    for _, s in pairs(Session._attached) do
      if s.tool and s.tool.name == tool.name then
        if conv_matches(s) or conv_matches(s.parent) then
          return (attach(s, "reuse"))
        end
      end
    end

    -- A tmux/zellij pane can keep the provider process alive without an
    -- attached terminal. Attach it instead of spawning a second `resume`
    -- for the same conversation, which would conflict with the live
    -- writer or fork the transcript.
    local attached_mux = {} ---@type table<string,boolean>
    for _, a in pairs(Session._attached) do
      if a.parent and a.parent.id then
        attached_mux[a.parent.id] = true
      end
      if a.mux_session then
        attached_mux[a.mux_session] = true
      end
      if a.id then
        attached_mux[a.id] = true
      end
    end
    for _, s in ipairs(Session.sessions({ refresh = true })) do
      if s.tool and s.tool.name == tool.name and not attached_mux[s.id] and conv_matches(s) then
        return (attach(s, "attach_mux"))
      end
    end

    local conv = { id = conv_id, provider = tool.name, resumable = true }
    local saved = { tool = tool.name, cwd = cwd, conversation = conv }
    -- Provider-owned writer state (e.g. codex thread-writer locks) covers
    -- live writers outside mux panes, like a CLI started manually in
    -- another terminal. Check synchronously so the caller gets an accurate
    -- error instead of a false ok=true before vim.schedule runs.
    local pre_ok, pre_reason = Resume.preflight(tool, saved)
    if not pre_ok and (pre_reason == "active_writer" or pre_reason == "writer_unknown") then
      local msg
      if pre_reason == "active_writer" then
        msg = ("CLI tool `%s` already has an active conversation writer; not starting a duplicate resume"):format(
          tool.name
        )
      else
        msg = ("CLI tool `%s` writer state could not be confirmed (flock is unavailable or failed); not starting a duplicate resume"):format(
          tool.name
        )
      end
      Util.error(msg)
      return { ok = false, error = pre_reason .. ": " .. msg }
    end

    local cmd, res_mode = Resume.command(tool, saved)
    if res_mode ~= "exact" or type(cmd) ~= "table" or #cmd == 0 then
      return { ok = false, error = "No exact resume command for " .. tool.name }
    end
    local entry = { started = vim.uv.now() }
    M._opening[opening_key] = entry
    local ok, err = pcall(function()
      local env = Resume.env(tool, saved)
      local effective_tool = tool:clone({
        cmd = cmd,
        env = type(env) == "table" and vim.tbl_extend("force", vim.deepcopy(tool.env or {}), env) or tool.env,
      })
      local sess = Session.new({
        tool = effective_tool,
        cwd = cwd,
        conversation = conv,
        title = type(opts.title) == "string" and opts.title ~= "" and opts.title or nil,
        skip_resume_prepare = true,
      })
      local result, live = attach(sess, mode)
      if not result.ok then
        error(result.error)
      end
      entry.session = live
      vim.defer_fn(function()
        if M._opening[opening_key] == entry then
          M._opening[opening_key] = nil
        end
      end, 10000)
    end)
    if not ok then
      M._opening[opening_key] = nil
      return { ok = false, error = tostring(err) }
    end
    return { ok = true, mode = mode, cwd = cwd }
  end

  if opts.sid and opts.sid ~= "" then
    for _, s in ipairs(Session.sessions({ refresh = true })) do
      if
        s.tool
        and s.tool.name == tool.name
        and (s.sid == opts.sid or s.id == opts.sid or s.mux_session == opts.sid)
      then
        return (attach(s, "attach_mux"))
      end
    end
    return { ok = false, error = "No matching live session" }
  end
  return (attach(Session.new({ tool = tool, cwd = cwd }), mode))
end

return M
