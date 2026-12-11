# Agent Cheat Sheet

`sidekick.nvim` — Neovim plugin integrating GitHub Copilot "Next Edit Suggestions" (NES) via Copilot's LSP.

## Commands

- `./scripts/test` – `mini.test` suite via Lazy.nvim harness (auto-installs deps). `LAZY_OFFLINE=1` to skip bootstrap.
- `./scripts/docs` – regenerates `README.md` via `lua/sidekick/docs.lua`. Never hand-edit generated sections.
- `./scripts/vimdoc` – regenerates `doc/sidekick.nvim.txt` from `README.md` via panvimdoc (needs `pandoc`; set `PANVIMDOC` to an existing checkout to skip the clone). Run `./scripts/docs` **first**. `doc/sidekick.nvim.txt` is generated — never hand-edit it.
- `stylua lua tests` / `selene` – format / lint.
- Neovim help lookup: `nvim --headless '+lua vim.cmd.help("nvim_buf_set_extmark")' +qall` (pipe through `rg -C4` for search).

## Rules

- Every change gets a `CHANGELOG.md` entry under a `## [Unreleased]` section at the top of the file (create it if missing), using `### Features` / `### Bug Fixes` / `### Docs` subheadings and a one-line bullet. Never rewrite released sections.
- Every release bumps the Android version: increment `versionCode` (must strictly increase, or `adb install -r` rejects the build) and set a new `versionName` in `app/android/app/build.gradle.kts`, or pass `-PversionCode=<n> -PversionName=<x.y.z>`. A release tag or GitHub Release without a version bump is invalid — say so instead of publishing.
- NES gating goes through the `Config.nes.enabled` callback so users can opt out globally (`vim.g.sidekick_nes = false`) or per buffer (`vim.b[buf].sidekick_nes = false`).
- New options belong in `lua/sidekick/config.lua` — docs are generated from it.
- `doc/sidekick.nvim.txt` is derived, not authored: run `./scripts/docs` then `./scripts/vimdoc` in the same change that touches `README.md` or any `:Sidekick` method docstring. A stale vimdoc silently hides new commands from `:help`.
- Diff logic changes require tests in `tests/diff_spec.lua`; status reporting changes in `tests/status_spec.lua`.
- Tests: `mini.test` assertions, table-driven where combinatorial. Stub Neovim APIs and restore them in `after_each`; use `debug.setupvalue` for upvalue-bound helpers. Stub `Config.get_client` or `vim.lsp` methods — never `vim.lsp._set_clients`.
- CI is headless and network-blocked: no third-party fetches in stubs or fixtures.
- Bridge media behaviour (`app/server/internal/bridge/media*.go`: extension allowlist, size caps, upload dir) is mirrored in `skills/` — change the matching `SKILL.md` and `CHANGELOG.md` in the same commit.

## Paths

- Remote sync (phone ↔ relay ↔ bridge): read `app/docs/remote-sync-design.md` (master), `remote-sync-server.md` (Go), `remote-sync-android.md` (Kotlin) before touching `app/server` or `app/android`.
- Release & update workflow (Android app / local bridge / `jdserver` relay): follow `app/docs/update-workflow.md` via `./scripts/update <relay|bridge|server|android|all>` (add `--release` for signed Android release APK). For a versioned release use `./scripts/release [android|bridge|all] [X.Y.Z]` — dry run by default, `--publish` bumps `versionCode`/`versionName`, builds, verifies the signature, tags and creates the GitHub Release.
- `skills/` – bridge media agent skills（发布用，安装 / 结构见 `skills/README.md`）· `.agents/skills/` – 本地开发 skills（agy-frontend / unslop / unslop-anything）
- `lua/sidekick/nes/diff.lua` – diff core
- `lua/sidekick/nes/init.lua` – NES orchestration
- `lua/sidekick/treesitter.lua` – treesitter helpers
- `lua/sidekick/status.lua` – status integration
- `tests/minit.lua` – test entry point
