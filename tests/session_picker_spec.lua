local Commands = require("sidekick.commands")
local Picker = require("sidekick.cli.session_picker")
local Session = require("sidekick.cli.session")
local Workspace = require("sidekick.cli.workspace")
describe("session selection", function()
  local sessions, candidates, terminals
  local Terminal = require("sidekick.cli.terminal")
  before_each(function()
    terminals = Terminal.terminals
    Terminal.terminals = {}
    sessions, candidates = Session.sessions, Workspace.candidates
    Session.sessions = function()
      return {}
    end
  end)
  after_each(function()
    Terminal.terminals = terminals
    Session.sessions, Workspace.candidates = sessions, candidates
  end)
  it("prefers the live App session to a saved copy", function()
    local cwd = vim.fn.getcwd()
    Workspace.candidates = function()
      return { { key = "stale", tool = "codex", conversation = { id = "c" }, cwd = cwd } }
    end
    local items = Picker.items({}, { { id = "active", tool = "codex", conversation = { id = "c" }, cwd = cwd } })
    assert.are.equal(1, #items)
    assert.are.equal("App", items[1].kind)
  end)
  it("discovers detached sessions once per selection", function()
    local calls = 0
    local items = {}
    local live = {}
    local state = require("sidekick.cli.state")
    local old = state.attach
    local attached = 0
    state.attach = function()
      attached = attached + 1
      return {}, true
    end
    for i = 1, 10 do
      items[i] = { kind = "Detached", id = "tmux " .. i }
      live[i] = { id = items[i].id, tool = { name = "codex" } }
    end
    Session.sessions = function()
      calls = calls + 1
      return live
    end
    local ok, err = pcall(Picker.open, items)
    state.attach = old
    assert.is_true(ok, tostring(err))
    assert.are.equal(1, calls)
    assert.are.equal(10, attached)
  end)
  it("parses directories without treating paths as Lua source", function()
    local _, opts = Commands.parse("cli workspace restore /tmp/project with spaces")
    assert.are.equal("/tmp/project with spaces", opts.cwd)
    local _, project = Commands.parse("cli workspace restore --project")
    assert.are.equal("project", project.scope)
    local root, matches = Workspace.scope(project)
    assert.is_true(matches(root .. "/sub"))
    assert.is_false(matches(root .. "-other"))
  end)
end)
