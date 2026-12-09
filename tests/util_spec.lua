---@module 'luassert'

local Util = require("sidekick.util")

describe("split_words", function()
  -- should split a string in alpha / non-alpha parts
  local cases = {
    { "abcd", { "abcd" } },
    { "abcd ", { "abcd", " " } },
    { " ", { " " } },
    { "abcd.", { "abcd", "." } },
    { "abcd.?", { "abcd", ".", "?" } },
    { "abc123", { "abc123" } },
    { "123abc", { "123abc" } },
    { "abc 123", { "abc", " ", "123" } },
    { "abc\t123", { "abc", "\t", "123" } },
    { "abc\n123", { "abc", "\n", "123" } },
    { "abc.def", { "abc", ".", "def" } },
    { "abc.def.ghi", { "abc", ".", "def", ".", "ghi" } },
    { "abc_def", { "abc_def" } },
    { "abc-def", { "abc", "-", "def" } },
    { "abc+def", { "abc", "+", "def" } },
    { "abc*def", { "abc", "*", "def" } },
    { "abc/def", { "abc", "/", "def" } },
    { "abc=def", { "abc", "=", "def" } },
    { "café", { "café" } },
    { "😀", { "😀" } },
    { "foo😀bar", { "foo", "😀", "bar" } },
    { "ありがとう", { "あ", "り", "が", "と", "う" } },
    {
      'local diff = require("sidekick.nes.diff").diff(edit)',
      {
        "local",
        " ",
        "diff",
        " ",
        "=",
        " ",
        "require",
        "(",
        '"',
        "sidekick",
        ".",
        "nes",
        ".",
        "diff",
        '"',
        ")",
        ".",
        "diff",
        "(",
        "edit",
        ")",
      },
    },
  }

  for _, case in ipairs(cases) do
    it(case[1] .. " => " .. vim.inspect(case[2]), function()
      -- vim.o.iskeyword = "@,48-57,_,192-255"
      assert.are.same(case[2], Util.split_words(case[1]))
    end)
  end
end)

describe("split_chars", function()
  -- ensure split_chars breaks strings into individual characters
  local cases = {
    { "abc", { "a", "b", "c" } },
    { "abc def", { "a", "b", "c", " ", "d", "e", "f" } },
    { "abc\tdef", { "a", "b", "c", "\t", "d", "e", "f" } },
    { "abc\ndef", { "a", "b", "c", "\n", "d", "e", "f" } },
    { "0.1", { "0", ".", "1" } },
    { "😀", { "😀" } },
    { "😀😃", { "😀", "😃" } },
    { "👍🏼", { "👍", "🏼" } },
    { "café", { "c", "a", "f", "é" } },
    { "ありがとう", { "あ", "り", "が", "と", "う" } },
  }

  for _, case in ipairs(cases) do
    it(case[1] .. " => " .. vim.inspect(case[2]), function()
      assert.are.same(case[2], Util.split_chars(case[1]))
    end)
  end
end)

describe("split_graphemes", function()
  it("keeps combining sequences together", function()
    assert.are.same(
      { "☀️", "á", "👨‍👩‍👧‍👦" },
      Util.split_graphemes("☀️á👨‍👩‍👧‍👦")
    )
  end)
end)

describe("curl", function()
  it("passes millisecond timeouts to curl", function()
    local old_exec = Util.exec
    local command
    Util.exec = function(cmd)
      command = cmd
      return { "response" }
    end

    local response = Util.curl("http://127.0.0.1/test", { timeout_ms = 1500 })

    Util.exec = old_exec
    assert.are.equal("response", response)
    assert.are.same({
      "curl",
      "-s",
      "-S",
      "--max-time",
      "1.500",
      "http://127.0.0.1/test",
    }, command)
  end)
end)

describe("list_state", function()
  it("lists JSON state records and ignores backups", function()
    local key = "test-list-state-" .. tostring(vim.uv.hrtime())
    local value = { tool = "codex", cwd = "/tmp/demo", conversation = { id = "conv-1" } }
    assert.is_true((Util.set_state(key, value)))
    local path = vim.fn.stdpath("state") .. "/sidekick/" .. key .. ".json"
    vim.fn.writefile({ "not json" }, path .. ".bak")

    local found
    for _, record in ipairs(Util.list_state()) do
      if record.key == key then
        found = record
        break
      end
    end

    Util.del_state(key)
    vim.fn.delete(path .. ".bak")
    assert.is_not_nil(found)
    assert.are.same(value, found.data)
  end)
end)
