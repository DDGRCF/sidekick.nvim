---@module 'luassert'

local Commands = require("sidekick.commands")
local Util = require("sidekick.util")

local function capture_errors()
  local errors = {}
  local original = Util.error
  Util.error = function(msg)
    table.insert(errors, msg)
  end
  return errors, function()
    Util.error = original
  end
end

describe("commands", function()
  describe("argparse", function()
    local cases = {
      {
        name = "returns empty table for empty string",
        input = "",
        expected = {},
      },
      {
        name = "parses bare identifiers",
        input = "name=copilot focus=true",
        expected = { name = "copilot", focus = true },
      },
      {
        name = "handles table values",
        input = 'name=copilot tags={"a","b","c"}',
        expected = { name = "copilot", tags = { "a", "b", "c" } },
      },
      {
        name = "handles table values with keys",
        input = "name=copilot foo = { a = 1, b = 2 }",
        expected = { name = "copilot", foo = { a = 1, b = 2 } },
      },
      {
        name = "reports invalid lua",
        input = "focus=",
        expected = nil,
        error_patterns = { "Invalid args" },
      },
    }

    for _, case in ipairs(cases) do
      it(case.name, function()
        local errors, restore = capture_errors()
        local result = Commands.argparse(case.input)
        restore()

        assert.are.same(case.expected, result)
        if case.error_patterns then
          assert.are.equal(#case.error_patterns, #errors)
          for i, pattern in ipairs(case.error_patterns) do
            assert.matches(pattern, errors[i])
          end
        else
          assert.are.same({}, errors)
        end
      end)
    end
  end)

  describe("parse", function()
    local function sorted(list)
      local copy = {}
      for _, value in ipairs(list or {}) do
        table.insert(copy, value)
      end
      table.sort(copy)
      return copy
    end

    local cases = {
      {
        name = "resolves nested command",
        input = "cli show name=copilot",
        expect_command = function()
          return Commands.commands.cli.show
        end,
        expected_args = { name = "copilot" },
      },
      {
        name = "accepts a positional tool for a new agent",
        input = "cli new codex focus=false",
        expect_command = function()
          return Commands.commands.cli.new
        end,
        expected_args = { name = "codex", focus = false },
      },
      {
        name = "passes a filter to the agent switcher",
        input = "cli switch filter=attention",
        expect_command = function()
          return Commands.commands.cli.switch
        end,
        expected_args = { filter = "attention" },
      },
      {
        name = "takes a bare positional session id with spaces for attach",
        input = "cli attach tmux 1057011 force=true",
        expect_command = function()
          return Commands.commands.cli.attach
        end,
        expected_args = { id = "tmux 1057011", force = true },
      },
      {
        name = "takes a bare positional session id for kill",
        input = "cli kill terminal: codex abc",
        expect_command = function()
          return Commands.commands.cli.kill
        end,
        expected_args = { id = "terminal: codex abc" },
      },
      {
        name = "completes root commands",
        input = "",
        expected_completions = { "cli", "icons", "nes" },
      },
      {
        name = "completes subcommands",
        input = "cli ",
        expected_completions = vim.tbl_keys(Commands.commands.cli),
      },
      {
        name = "filters by prefix",
        input = "cli s",
        expected_completions = { "select", "send", "sessions", "show", "status", "switch", "sync" },
      },
      {
        name = "includes fork in cli completions",
        input = "cli f",
        expected_completions = { "focus", "fork" },
      },
      {
        name = "includes running agent references in cli completions",
        input = "cli r",
        expected_completions = { "reference", "rename", "resize" },
      },
      {
        name = "returns empty for unknown command",
        input = "bogus",
        expected_completions = {},
      },
    }

    for _, case in ipairs(cases) do
      it(case.name, function()
        local errors, restore = capture_errors()
        local cmd, args = Commands.parse(case.input)
        restore()

        assert.are.same({}, errors)
        if case.expect_command then
          assert.are.equal(case.expect_command(), cmd)
          assert.are.same(case.expected_args, args)
        else
          assert.are.same(sorted(case.expected_completions), sorted(cmd or {}))
        end
      end)
    end
  end)

  describe("complete", function()
    local function sorted(list)
      local copy = {}
      for _, value in ipairs(list or {}) do
        table.insert(copy, value)
      end
      table.sort(copy)
      return copy
    end

    local cases = {
      {
        name = "strips command prefix",
        input = "Sidekick ",
        expected = { "cli", "icons", "nes" },
      },
      {
        name = "suggests subcommands",
        input = "Sidekick cli s",
        expected = { "select", "send", "sessions", "show", "status", "switch", "sync" },
      },
      {
        name = "suggests tools for a new agent",
        input = "Sidekick cli new co",
        expected = { "codex", "copilot" },
      },
      {
        name = "suggests agent switch filters",
        input = "Sidekick cli switch filter=att",
        expected = { "filter=attention" },
      },
      {
        name = "returns empty when no matches",
        input = "Sidekick unknown",
        expected = {},
      },
    }

    for _, case in ipairs(cases) do
      it(case.name, function()
        local result = Commands.complete(case.input)
        assert.are.same(sorted(case.expected), sorted(result))
      end)
    end
  end)

  describe("cmd", function()
    local original_commands
    local calls

    local cases = {
      {
        name = "executes resolved command",
        input = "cli show focus=true",
        expected_calls = {
          { name = "cli.show", args = { focus = true } },
        },
        expected_errors = {},
      },
      {
        name = "reports invalid args",
        input = "cli show focus=",
        expected_calls = {},
        error_patterns = { "Invalid args" },
      },
      {
        name = "reports unknown command",
        input = "bogus",
        expected_calls = {},
        error_patterns = { "Invalid command" },
      },
    }

    before_each(function()
      original_commands = Commands.commands
      calls = {}
      Commands.commands = {
        cli = {
          show = function(args)
            table.insert(calls, { name = "cli.show", args = vim.deepcopy(args) })
          end,
        },
      }
    end)

    after_each(function()
      Commands.commands = original_commands
      calls = nil
    end)

    for _, case in ipairs(cases) do
      it(case.name, function()
        local errors, restore = capture_errors()
        Commands.cmd({ args = case.input })
        restore()

        assert.are.same(case.expected_calls, calls or {})
        if case.error_patterns then
          assert.are.equal(#case.error_patterns, #errors)
          for i, pattern in ipairs(case.error_patterns) do
            assert.matches(pattern, errors[i])
          end
        else
          assert.are.same({}, errors)
        end
      end)
    end
  end)
end)
