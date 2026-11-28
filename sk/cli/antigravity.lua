local Status = require("sidekick.cli.status")

---@type sidekick.cli.Config
return {
  -- Fullscreen mode pins the prompt bar to the panel bottom and is
  -- flicker-free, while agy's inline renderer floats the dock below the
  -- transcript and may flicker or truncate (its own `/config` wording).
  -- Session capture is process-file-scan based, so the alternate screen
  -- breaks neither resume nor fork verification. `--settings` keeps the
  -- choice self-contained instead of relying on the user's settings.json.
  cmd = { "agy", "--settings", '{"altScreenMode":"always"}' },
  capabilities = {
    resume = true,
    fork = true,
    continue = true,
    managed_session = false,
  },
  docs = {
    description = "Google Antigravity CLI",
    install = "curl -fsSL https://antigravity.google/cli/install.sh | bash",
  },
  is_proc = "\\<agy\\>",
  native_scroll = true,
  url = "https://antigravity.google/download#antigravity-cli",
  resume = require("sidekick.cli.provider_sessions").adapter("antigravity", { "--conversation" }),
  fork = {
    command = function(tool, conversation)
      local cmd = vim.deepcopy(tool.cmd)
      vim.list_extend(cmd, { "--conversation", conversation.id })
      return cmd
    end,
    after_start = function(_, terminal, conversation)
      if type(terminal.send) ~= "function" or type(terminal.submit) ~= "function" then
        return false, "terminal input is unavailable"
      end
      local project_id = conversation.data and conversation.data.project_id
      local command = "/fork"
      if type(project_id) == "string" and project_id:match("^[%w_.%-]+$") then
        command = "/fork " .. project_id
      end
      terminal:send(command)
      terminal:submit()
      return true
    end,
  },
  continue = { "--continue" },
  -- Best effort: most agent TUIs print an interrupt hint in the footer while a
  -- turn runs. This only overrides the quiet-output heuristic when it matches.
  status = Status.markers({ busy = Status.INTERRUPT_HINT }),
}
