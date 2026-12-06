---@module 'luassert'

local Config = require("sidekick.config")
local ProviderSessions = require("sidekick.cli.provider_sessions")
local Resume = require("sidekick.cli.resume")

describe("non-blocking resume verification", function()
  local original = {}

  before_each(function()
    original.timeout = Config.cli.workspace.resume_timeout_ms
    Config.cli.workspace.resume_timeout_ms = 300
  end)

  after_each(function()
    Config.cli.workspace.resume_timeout_ms = original.timeout
    Config.cli.provider_sessions = original.provider_sessions
  end)

  local function terminal(over)
    return vim.tbl_extend("force", {
      closed = false,
      cwd = "/tmp",
      is_running = function()
        return true
      end,
    }, over or {})
  end

  it("returns immediately while the answer is still pending", function()
    local called
    local started = false
    ProviderSessions.verify_poll_async({
      provider = "codex",
      terminal = terminal(),
      conversation = { id = "c1" },
      timeout = 200,
      step = function()
        -- Never answers: the whole timeout must elapse.
        return nil
      end,
      cb = function(matched, reason)
        called = { matched = matched, reason = reason }
      end,
    })
    started = called == nil
    assert.is_true(started, "the caller must not block on the answer")
  end)

  it("reports the decision as soon as the provider answers", function()
    local called
    local polls = 0
    ProviderSessions.verify_poll_async({
      provider = "codex",
      terminal = terminal(),
      conversation = { id = "c1" },
      timeout = 5000,
      step = function()
        polls = polls + 1
        -- `nil` means "keep waiting"; `false` is a final answer.
        return polls >= 2 and true or nil
      end,
      cb = function(matched)
        called = matched
      end,
    })
    assert.is_true(vim.wait(2000, function()
      return called ~= nil
    end))
    assert.is_true(called)
    -- Answered long before the 5s cap: a successful verify must not wait it out.
    assert.is_true(polls < 5)
  end)

  it("gives up when the terminal dies while waiting", function()
    local called
    local term = terminal()
    ProviderSessions.verify_poll_async({
      provider = "codex",
      terminal = term,
      conversation = { id = "c1" },
      timeout = 5000,
      step = function()
        return nil
      end,
      cb = function(matched, reason)
        called = { matched = matched, reason = reason }
      end,
    })
    term.closed = true
    assert.is_true(vim.wait(2000, function()
      return called ~= nil
    end))
    assert.is_false(called.matched)
    assert.is_truthy(called.reason:find("closed", 1, true))
  end)

  it("reports a timeout instead of waiting forever", function()
    local called
    ProviderSessions.verify_poll_async({
      provider = "codex",
      terminal = terminal(),
      conversation = { id = "c1" },
      timeout = 120,
      step = function()
        return nil
      end,
      cb = function(matched, reason)
        called = { matched = matched, reason = reason }
      end,
    })
    assert.is_true(vim.wait(3000, function()
      return called ~= nil
    end))
    assert.is_false(called.matched)
    assert.is_truthy(called.reason:find("did not confirm", 1, true))
  end)

  it("surfaces an error thrown by the provider step", function()
    local called
    ProviderSessions.verify_poll_async({
      provider = "codex",
      terminal = terminal(),
      conversation = { id = "c1" },
      timeout = 500,
      step = function()
        error("provider exploded")
      end,
      cb = function(matched, reason)
        called = { matched = matched, reason = reason }
      end,
    })
    assert.is_true(vim.wait(2000, function()
      return called ~= nil
    end))
    assert.is_false(called.matched)
    assert.is_truthy(called.reason:find("provider exploded", 1, true))
  end)

  it("only offers the non-blocking path for pollable providers", function()
    assert.is_true(Resume.can_verify_async(Config.tools().codex))
    assert.is_true(Resume.can_verify_async(Config.tools().pi))
    assert.is_true(Resume.can_verify_async(Config.tools().omp))
    assert.is_true(Resume.can_verify_async(Config.tools().copilot))
    -- A tool whose adapter has no `verify_step` cannot be polled, so callers
    -- must fall back to the blocking verify rather than hang on a dead timer.
    local plain = Config.tools().codex:clone()
    plain.config = { resume = {} }
    assert.is_false(Resume.can_verify_async(plain))
  end)

  it("treats nil from a synchronous verify adapter as indeterminate instead of failing", function()
    local devin_like = {
      name = "devin",
      cmd = { "devin" },
      config = {
        resume = {
          args = { "--resume" },
          verify = function()
            return nil
          end,
        },
      },
    }
    local outcome
    local async = Resume.verify_async(devin_like, terminal(), {
      conversation = { id = "devin-1", provider = "devin", resumable = true },
    }, function(matched)
      outcome = matched
    end)
    assert.is_false(async)
    assert.is_true(outcome)
  end)
end)
