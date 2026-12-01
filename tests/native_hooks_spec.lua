---@module 'luassert'

local Hooks = require("sidekick.cli.native_hooks")

describe("cli native hooks installer", function()
  local home ---@type string?
  local original_xdg

  local function read_json(path)
    return vim.json.decode(table.concat(vim.fn.readfile(path), " "))
  end

  local function install()
    return Hooks.install({
      home = home,
      bridge = vim.api.nvim_get_runtime_file("scripts/sidekick-event-bridge", false)[1],
    })
  end

  before_each(function()
    original_xdg = vim.env.XDG_STATE_HOME
    home = vim.fn.tempname()
    vim.fn.mkdir(home, "p")
    vim.env.XDG_STATE_HOME = home .. "/state"
  end)

  after_each(function()
    vim.env.XDG_STATE_HOME = original_xdg
    if home then
      vim.fn.delete(home, "rf")
      home = nil
    end
  end)

  it("merges Claude-format hooks idempotently without dropping existing hooks", function()
    local path = home .. "/.codex/hooks.json"
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "w"))
    fd:write([=[{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo keep","timeout":10}]}]}}]=])
    fd:close()

    local first = install()
    assert.is_true(first.codex)
    local data = read_json(path)
    assert.are.equal("echo keep", data.hooks.SessionStart[1].hooks[1].command)
    assert.truthy(data.hooks.SessionStart[2].hooks[1].command:find("codex", 1, true))

    assert.is_true(install().codex)
    data = read_json(path)
    assert.are.equal(2, #data.hooks.SessionStart)
    assert.truthy(data.hooks.UserPromptSubmit[1].hooks[1].command:find("XDG_STATE_HOME", 1, true))
  end)

  it("uses Antigravity's named-hook shape and Cursor's flat hooks.json", function()
    local results = install()
    assert.is_true(results.agy)
    assert.is_true(results.cursor)

    local agy = read_json(home .. "/.gemini/config/hooks.json")
    assert.truthy(agy.sidekick.PreInvocation[1].command:find("agy", 1, true))
    assert.are.equal("command", agy.sidekick.PreInvocation[1].type)

    local cursor = read_json(home .. "/.cursor/hooks.json")
    assert.are.equal(1, cursor.version)
    assert.truthy(cursor.hooks.beforeSubmitPrompt[1].command:find("cursor", 1, true))
    assert.truthy(cursor.hooks.stop[1].command:find("cursor", 1, true))
    assert.are.equal(1, vim.fn.executable(home .. "/state/nvim/sidekick/bin/sidekick-event-bridge"))
  end)

  it("preserves existing Cursor hooks while merging idempotently", function()
    local path = home .. "/.cursor/hooks.json"
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "w"))
    fd:write([=[{"version":1,"hooks":{"beforeSubmitPrompt":[{"command":"echo keep"}]}}]=])
    fd:close()

    assert.is_true(install().cursor)
    local data = read_json(path)
    assert.are.equal("echo keep", data.hooks.beforeSubmitPrompt[1].command)
    assert.truthy(data.hooks.beforeSubmitPrompt[2].command:find("cursor", 1, true))

    assert.is_true(install().cursor)
    assert.are.equal(2, #read_json(path).hooks.beforeSubmitPrompt)
  end)

  it("installs the Pi extension where Pi auto-discovers it", function()
    assert.is_true(install().pi)
    local path = home .. "/.pi/agent/extensions/pi-sidekick.ts"
    assert.are.equal(1, vim.fn.filereadable(path))
    local installed = table.concat(vim.fn.readfile(path), "\n")
    local bundled =
      table.concat(vim.fn.readfile(vim.api.nvim_get_runtime_file("sk/extensions/pi-sidekick.ts", false)[1]), "\n")
    assert.are.equal(bundled, installed)
  end)

  it("reports a global extension install only when the copies are identical", function()
    local name = "pi-sidekick.ts"
    local dir = home .. "/.pi/agent/extensions"
    assert.is_false(Hooks.installed_globally(name, dir))

    install()
    assert.is_true(Hooks.installed_globally(name, dir))

    -- A stale global copy must not suppress `--extension`: Pi then loads only
    -- the old build, and lifecycle events would come from outdated logic.
    local fd = assert(io.open(dir .. "/" .. name, "a"))
    fd:write("\n// drift\n")
    fd:close()
    assert.is_false(Hooks.installed_globally(name, dir))
  end)
end)
