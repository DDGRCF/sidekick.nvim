-- Local Bridge control socket. No subscriptions run while the view is closed.
local Util = require("sidekick.util")
local M = {}
local views = {}

local function socket()
  if not vim.uv.getuid then
    return
  end
  local path = vim.env.SIDEKICK_BRIDGE_SOCKET
  if not path or path == "" then
    local dir = vim.env.XDG_RUNTIME_DIR
    path = dir and dir ~= "" and (dir .. "/sidekick-bridge.sock")
      or ("%s/sidekick-bridge-%d.sock"):format(vim.uv.os_tmpdir(), vim.uv.getuid())
  end
  local st = vim.uv.fs_lstat(path)
  if st and st.type == "socket" and st.uid == vim.uv.getuid() and bit.band(st.mode, 63) == 0 then
    return path
  end
end

function M.request(req, cb)
  local path = socket()
  if not path then
    vim.schedule(function()
      cb(nil, "Bridge socket unavailable")
    end)
    return function() end
  end
  local pipe = vim.uv.new_pipe(false)
  local timer = vim.uv.new_timer()
  local closed = false
  local function close()
    if closed then
      return
    end
    closed = true
    if not timer:is_closing() then
      timer:close()
    end
    pipe:close()
  end
  local function fail(err)
    if closed then
      return
    end
    close()
    vim.schedule(function()
      cb(nil, err or "Bridge disconnected")
    end)
  end
  local payload = vim.json.encode(req) .. "\n"
  timer:start(req.cmd == "rpc_takeover" and 30000 or req.cmd == "rpc_send" and 15000 or 3500, 0, function()
    fail("Bridge timed out")
  end)
  pipe:connect(path, function(err)
    if closed then
      return
    end
    if err then
      return fail(err)
    end
    pipe:write(payload, function(e)
      if e then
        fail(e)
      end
    end)
    local pending = ""
    pipe:read_start(function(e, chunk)
      if closed then
        return
      end
      if not chunk then
        return fail(e)
      end
      pending = pending .. chunk
      if #pending > 8 * 1024 * 1024 then
        return fail("Bridge response too large")
      end
      while true do
        local i = pending:find("\n", 1, true)
        if not i then
          break
        end
        local line = pending:sub(1, i - 1)
        pending = pending:sub(i + 1)
        local ok, frame = pcall(vim.json.decode, line)
        if not ok or type(frame) ~= "table" then
          return fail("Invalid Bridge response")
        end
        if not frame.ok then
          return fail(frame.error or "Bridge request failed")
        end
        timer:stop()
        vim.schedule(function()
          cb(frame)
        end)
        if req.cmd ~= "rpc_watch" then
          close()
          return
        end
      end
    end)
  end)
  return close
end

local function render(v)
  if v.pending then
    return
  end
  v.pending = true
  vim.defer_fn(function()
    v.pending = false
    if views[v.id] ~= v or not vim.api.nvim_buf_is_valid(v.buf) then
      return
    end
    local win = vim.fn.bufwinid(v.buf)
    local follow = win ~= -1
      and (v.first or vim.api.nvim_win_get_cursor(win)[1] >= vim.api.nvim_buf_line_count(v.buf) - 1)
    local header = {
      ("%s  ·  %s  ·  %s"):format(v.tool, v.status, v.shared and "Shared  [i] Send" or "Observe  [i] Share"),
      "[Enter] Tool output   [t] Take over   [r] Reconnect   [q] Detach",
      "",
    }
    vim.bo[v.buf].modifiable = true
    if not v.tail then
      vim.api.nvim_buf_set_lines(v.buf, 0, -1, false, header)
      v.tail = #header
    else
      vim.api.nvim_buf_set_lines(v.buf, 0, 1, false, { header[1] })
    end
    if v.trim > 0 then
      vim.api.nvim_buf_set_lines(v.buf, #header, #header + v.trim, false, {})
      v.tail = v.tail - v.trim
      v.trim = 0
    end
    -- Replace only the previous draft, inserting newly committed rows before it.
    local append = {}
    for index = v.rendered + 1, #v.entries do
      vim.list_extend(append, v.entries[index].lines)
    end
    v.rendered = #v.entries
    local committed = #append
    if v.draft then
      vim.list_extend(append, v.draft)
    end
    vim.api.nvim_buf_set_lines(v.buf, v.tail, -1, false, append)
    v.tail = v.tail + committed
    vim.bo[v.buf].modifiable = false
    if follow then
      vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(v.buf), 0 })
    end
    v.first = false
  end, 50)
end

local function lines(text)
  return vim.split(text:gsub("\r", ""), "\n", { plain = true })
end

local function reset(v)
  v.entries = {}
  v.bytes, v.seq, v.rendered, v.trim = 0, 0, 0, 0
  v.anchor, v.draft, v.tail = nil, nil, nil
  v.first = true
end

local function subscribe(v)
  if v.cancel then
    v.cancel()
  end
  v.generation = v.generation + 1
  local generation = v.generation
  v.failure = nil
  v.status = "Connecting"
  v.connected = false
  render(v)
  v.cancel = M.request(
    { cmd = "rpc_watch", id = v.id, conv = v.conv, after = v.seq, anchor = v.anchor },
    function(f, err)
      if views[v.id] ~= v or generation ~= v.generation then
        return
      end
      if not f then
        v.failure = err
        v.status = err
        if
          v.connected
          and not v.taking
          and err == "Bridge disconnected"
          and (not v.retry or vim.uv.now() - v.retry > 30000)
        then
          v.retry = vim.uv.now()
          vim.defer_fn(function()
            if views[v.id] == v and generation == v.generation and not v.connected and not v.taking then
              subscribe(v)
            end
          end, 1000)
        end
        v.connected = false
        v.shared = false
      elseif f.session then
        local conv = (f.session.conversation or {}).id or ""
        if v.connected and v.conv ~= "" and conv ~= v.conv then
          v.status = "Conversation changed · reopen"
          v.generation = v.generation + 1
          v.unsent = nil
          v.cancel()
          v.connected = false
          v.shared = false
        else
          if conv ~= v.conv then
            v.unsent = nil
          end
          if f.reset or (v.conv ~= "" and conv ~= v.conv) then
            reset(v)
          end
          if not v.connected then
            v.draft = nil
          end
          v.connected = true
          v.cwd = f.session.cwd or v.cwd
          v.conv = conv
          v.status = f.session.status_text or "Connected"
        end
      elseif f.reset then
        reset(v)
      elseif f.seq and f.seq > v.seq then
        v.seq, v.anchor = f.seq, f.anchor
        if f.role == "ASSISTANT" then
          v.draft = nil
        end
        if f.text ~= "" then
          local entry = lines(f.text)
          table.insert(entry, 1, "## " .. f.role)
          table.insert(entry, "")
          table.insert(v.entries, { lines = entry, size = #f.text, seq = f.seq, anchor = f.anchor, result = f.result })
          v.bytes = v.bytes + #f.text
          while #v.entries > 1 and (#v.entries > 100 or v.bytes > 3 * 1024 * 1024) do
            local removed = table.remove(v.entries, 1)
            v.bytes = v.bytes - removed.size
            if v.rendered > 0 then
              v.rendered = v.rendered - 1
              v.trim = v.trim + #removed.lines
            end
          end
        end
      elseif f.draft ~= nil then
        v.draft = f.draft and lines(f.text) or nil
        if f.status ~= "" then
          v.status = f.status
        end
      elseif f.request then
        v.status = f.resolved and "Connected" or "Action required in App"
      elseif f.running ~= nil then
        v.status = f.running and "Running" or "Connected"
      end
      render(v)
    end
  )
end

function M.detach(id)
  local v = views[id or vim.b.sidekick_rpc_sid]
  if not v then
    return false
  end
  vim.api.nvim_buf_delete(v.buf, { force = true })
  return true
end

function M.open(session, focus)
  local id = session.id
  if not id or id == "" or not socket() then
    return { ok = false, error = "Local Bridge unavailable" }
  end
  local existing = views[id]
  if existing then
    local win = vim.fn.win_findbuf(existing.buf)[1] or -1
    if win ~= -1 and focus ~= false then
      vim.api.nvim_set_current_win(win)
    end
    if not existing.connected then
      local conv = (session.conversation or {}).id or ""
      if conv ~= existing.conv then
        existing.unsent = nil
        reset(existing)
      end
      existing.conv = conv
      subscribe(existing)
    end
    return { ok = true, mode = "shared" }
  end
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(
    buf,
    focus ~= false,
    { split = "right", width = math.max(24, math.floor(vim.o.columns * 0.43)) }
  )
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].undolevels = -1
  vim.bo[buf].modeline = false
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modifiable = false
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.b[buf].sidekick_rpc_sid = id
  local v = {
    cwd = session.cwd,
    buf = buf,
    id = id,
    tool = session.tool,
    conv = (session.conversation or {}).id or "",

    generation = 0,
  }
  reset(v)
  views[id] = v
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      views[id] = nil
      if v.cancel then
        v.cancel()
      end
    end,
  })
  vim.keymap.set("n", "q", function()
    M.detach(id)
  end, { buffer = buf })
  vim.keymap.set("n", "r", function()
    subscribe(v)
  end, { buffer = buf })
  vim.keymap.set("n", "<CR>", function()
    if v.pending or not v.connected then
      return
    end
    local row = vim.api.nvim_win_get_cursor(0)[1] - 3
    if row <= 0 then
      return
    end
    for _, entry in ipairs(v.entries) do
      row = row - #entry.lines
      if row <= 0 then
        if not entry.result then
          return
        end
        local generation = v.generation
        M.request(
          { cmd = "rpc_result", id = id, conv = v.conv, after = entry.seq, anchor = entry.anchor },
          function(resp, err)
            if views[id] ~= v or generation ~= v.generation or vim.api.nvim_get_current_buf() ~= buf then
              return
            end
            if not resp then
              return Util.warn(err)
            end
            vim.lsp.util.open_floating_preview(lines(resp.status.output), "plaintext", {
              border = "rounded",
              max_height = math.floor(vim.o.lines * 0.6),
              max_width = math.floor(vim.o.columns * 0.8),
            })
          end
        )
        return
      end
    end
  end, { buffer = buf })
  vim.keymap.set("n", "t", function()
    if not v.connected or v.sending or v.taking then
      return
    end
    if
      vim.g.sidekick_disable_remote_bridge
      or v.conv == ""
      or vim.v.servername == ""
      or not require("sidekick.cli.remote_bridge").register_server()
    then
      return Util.warn("No resumable conversation or registered editor")
    end
    local check =
      require("sidekick.cli.remote_bridge").can_resume({ tool = v.tool, cwd = v.cwd, conversation_id = v.conv })
    if not check.ok then
      return Util.warn(check.error)
    end
    if vim.fn.confirm("Stop the App process and resume in this editor?", "&Take over\n&Cancel", 2) ~= 1 then
      return
    end
    v.taking = true
    M.request({ cmd = "rpc_takeover", server = vim.v.servername, id = id, conv = v.conv }, function(res, err)
      v.taking = false
      if not res then
        if views[id] == v and not v.connected then
          subscribe(v)
        end
        return Util.warn(err)
      end
      if views[id] == v then
        M.detach(id)
      end
    end)
  end, { buffer = buf })
  vim.keymap.set("n", "i", function()
    if not v.connected or v.sending or v.taking then
      return
    end
    if not v.shared then
      if vim.fn.confirm("Share control with the App? The running task stays connected.", "&Share\n&Cancel", 2) ~= 1 then
        return
      end
      v.shared = true
      render(v)
    end
    local conv, generation = v.conv, v.generation
    vim.ui.input({ prompt = "Send to " .. v.tool .. ": ", default = v.unsent }, function(text)
      if
        not text
        or vim.trim(text) == ""
        or views[id] ~= v
        or not v.connected
        or conv ~= v.conv
        or v.sending
        or v.taking
        or generation ~= v.generation
      then
        return
      end
      v.sending = true
      M.request({ cmd = "rpc_send", id = id, conv = conv, text = text }, function(resp, err)
        v.sending = false
        if views[id] ~= v or conv ~= v.conv then
          return
        end
        if resp then
          v.unsent = nil
        else
          v.unsent = text
          Util.warn(err .. " · check delivery before retrying")
        end
      end)
    end)
  end, { buffer = buf })
  subscribe(v)
  return { ok = true, mode = "shared" }
end

-- A phone-initiated request must acknowledge the actual subscription,
-- not just creation of the split. vim.wait keeps the editor event loop alive.
function M.open_remote(opts)
  local was_open = views[opts.sid] ~= nil
  local res =
    M.open({ id = opts.sid, tool = opts.tool, cwd = opts.cwd, conversation = { id = opts.conversation_id } }, false)
  if not res.ok then
    return res
  end
  local v = views[opts.sid]
  vim.wait(1200, function()
    return views[opts.sid] ~= v or v.connected or v.failure ~= nil
  end, 15)
  if views[opts.sid] ~= v or not v.connected or (opts.conversation_id and opts.conversation_id ~= v.conv) then
    if not was_open and views[opts.sid] == v then
      M.detach(opts.sid)
    end
    return { ok = false, error = v.failure or "Subscription unavailable" }
  end
  return res
end

return M
