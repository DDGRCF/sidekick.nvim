local Rpc = require("sidekick.cli.rpc")
describe("Bridge shared editor view", function()
  local path, old, server, peer
  before_each(function()
    old = vim.env.SIDEKICK_BRIDGE_SOCKET
    path = vim.fn.tempname()
    vim.env.SIDEKICK_BRIDGE_SOCKET = path
    server = vim.uv.new_pipe(false)
    assert(server:bind(path))
    vim.uv.fs_chmod(path, 384)
  end)
  after_each(function()
    Rpc.detach("active")
    if peer and not peer:is_closing() then
      peer:close()
    end
    server:close()
    vim.uv.fs_unlink(path)
    vim.env.SIDEKICK_BRIDGE_SOCKET = old
  end)
  it("renders partial and committed messages once, releasing the idle stream on detach", function()
    local disconnected = false
    server:listen(1, function()
      peer = vim.uv.new_pipe(false)
      server:accept(peer)
      peer:read_start(function(_, data)
        if not data then
          disconnected = true
          return
        end
        peer:write('{"ok":true,"session":{"id":"active","conversation":{"id":"c1"}}}\n{"ok":true,"seq":1,')
        peer:write('"role":"USER","text":"hello"}\n{"ok":true,"draft":true,"text":"working","status":"writing"}\n')
      end)
    end)
    assert.is_true(Rpc.open({ id = "active", tool = "codex" }).ok)
    local buf = vim.api.nvim_get_current_buf()
    local function body()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end
    assert.is_true(vim.wait(1000, function()
      return body():find("working", 1, true) ~= nil
    end))
    assert.is_truthy(body():find("hello"))
    peer:write(
      '{"ok":true,"seq":2,"role":"ASSISTANT","text":"answer"}\n{"ok":true,"seq":2,"role":"ASSISTANT","text":"answer"}\n'
    )
    assert.is_true(vim.wait(1000, function()
      return body():find("answer", 1, true) ~= nil
    end))
    assert.is_nil(body():find("working"))
    assert.are.equal(1, select(2, body():gsub("answer", "")))
    assert.is_true(Rpc.detach("active"))
    assert.is_true(vim.wait(1000, function()
      return disconnected
    end))
  end)
  it("rejects a socket readable by other users", function()
    vim.uv.fs_chmod(path, 438)
    assert.is_false(Rpc.open({ id = "active", tool = "codex" }).ok)
  end)
end)
