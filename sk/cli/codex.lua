local Status = require("sidekick.cli.status")

---@type sidekick.cli.Config
return {
  -- Codex defaults to fullscreen mode: the composer stays pinned to the
  -- bottom of the panel and popups open right above it — the forced inline
  -- mode floated the dock at the top of the grid (measured on 0.172: input at
  -- row 10 of 32). Session capture is process-file-scan based, so the
  -- alternate screen breaks neither resume nor fork verification.
  cmd = { "codex" },
  capabilities = {
    resume = true,
    fork = true,
    continue = true,
    managed_session = false,
  },
  docs = {
    description = "OpenAI Codex CLI",
    install = "See [OpenAI docs](https://github.com/openai/codex)",
  },
  is_proc = "\\<codex\\>",
  native_scroll = true,
  -- Codex prints the interrupt shortcut next to the elapsed timer while a
  -- turn runs. There is no stable idle footer, so `done` still comes from the
  -- generic quiet-output fallback.
  status = Status.markers({
    busy = Status.INTERRUPT_HINT,
    -- Permission prompts of codex 0.172 (strings from the binary): the
    -- question header is the stable part, the option rows below it rewrap
    -- with the terminal width.
    waiting = {
      "Would you like to grant these permissions?",
      "Would you like to make the following edits?",
    },
  }),
  url = "https://github.com/openai/codex",
  usage = require("sidekick.cli.agent_usage").codex,
  resume = require("sidekick.cli.provider_sessions").adapter("codex", { "resume" }),
  fork = { "fork" },
  continue = { "resume", "--last" },
}
