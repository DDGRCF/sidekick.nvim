# Changelog

## [Unreleased]

### Features
- Remote sync & Android: show real-time agent activity states (`等待审批` / `等你回答` / `工作中 · Xs` / `异常中断` / `空闲`) and inline action summaries in `BridgeScreen` session and history rows (replacing the uniform `LIVE` badge) backed by `Session.activity` (`SessionActivity` proto populated by RPC runtime state and mux native hook event logs in `internal/state/events.go`) plus live `STREAM_NOTIFY` updates via `AgentEventNotifier`, and upgrade `Icons.kt` with custom stroked vector icons for `codex`, `claude`, `pi`, `devin`, and `antigravity`.
- macOS: report disabled `macmeta` in `:checkhealth sidekick` with the per-terminal setting that re-enables Option→Alt (Ghostty `macos-option-as-alt`, kitty `macos_option_as_alt`, WezTerm, iTerm2, Alacritty, Terminal.app), since every default `<m-…>` keymap silently no-ops when the terminal sends Option as a unicode character.
- CLI: cross-process single-writer ownership for conversation resumes — exact resume commands are wrapped in `flock -n <state>/writer-locks/<provider>-<sha256>.lock` so duplicate resumes across nvim instances, workspace restores and headless bridge launches fail fast instead of forking the transcript, and `Resume.preflight` reports `active_writer`/`writer_unknown` from the kernel lock state (mirrored byte-for-byte by the Go bridge `internal/writerlock`).
- CLI: live-refresh open scrollback snapshots with new agent output (async mux/nvim re-dump every 400ms), preserving the reading position unless already following the bottom.

* **cli:** add a native agent-event watcher (`sidekick.cli.native_events`) — incrementally watch and parse bridge-written hook JSONL, map Claude-compatible, Pi/OMP sideband, and grok `turn_*`/`permission_*` lifecycle events into activity states, dispatch them live to matching terminals (including mux parent conversations), and give them precedence over footer markers; submitting input invalidates pre-submit hook state so a stale `Stop` cannot race a new turn, native sessions bypass the quiet-output fallback, and terminal process exit still wins over sticky hook state
* **cli:** consume Pi/OMP managed-session sideband `.events.jsonl` files through the native watcher — files are registered from the managed control path, dynamically rebound to the real provider session id on `session_start`, and OMP now emits the same lifecycle-only sideband events as Pi
* **cli:** install idempotent native lifecycle hooks for claude/codex/grok/devin/agy plus Cursor's native flat `hooks.json` (`sidekick.cli.native_hooks`, the bridge script is copied under the Neovim state dir, existing user hooks preserved, `cli.status.native_hooks = false` or `SIDEKICK_NATIVE_HOOKS=0` disables installation); Claude embeds the same bridge in its inline `--settings` because sidekick's fullscreen settings otherwise bypass user-level hooks
* **remote:** add headless Neovim CLI launcher `sk/cli/remote.lua` with session state cleanup and `tests/remote_spec.lua` coverage
* **remote-server:** implement `sidekick-bridge` and `sidekick-relay` (P1–P4: tmux/zellij mux, codex/claude/pi/devin history providers + watch, SQLite + Ed25519 JWT/OAuth/TOTP/device-flow auth, Noise XXpsk3/KK + L2 chunking, WSS hub, bridge daemon/CLI, Docker/Caddy deploy, workspace-validated Tier A agent media return (`MediaPart`/`GetMedia`) plus disk-backed audio/video streaming up to 24 MiB and zero-relay-storage E2E chunked `UploadMedia` up to 16 MiB into `<cwd>/.sidekick/attachments/` with auto `.gitignore`, and in-process e2e tests)
* **remote-server:** add an embedded admin console at `/admin/ui` — Next.js static export (shadcn/ui) built into the relay binary via `go:embed`, GitHub OAuth + TOTP browser login, user disable/enable and audit-log views, `make admin-ui`, and a Node build stage in the Dockerfile
* **remote-server:** surface real activity in the admin console — `GET /admin/users` gains `avatar_url`/`last_seen_at`/`audit_events` from one `GROUP BY` over the audit table, `GET /admin/audit/stats?days=N` buckets events per local day (`{total,negative}`, clamped 1..90), and the UI adds a 14-day activity histogram, day-grouped audit rows, GitHub avatars with an initials fallback, and a `cmd/devtoken` helper for password-less local demos
* **remote-server:** rebuild the admin console login screen around real instance data — public `GET /auth/relay` (`public_url`, `require_totp`), a code-drawn phone→relay→bridge path explaining the ciphertext-only routing, and a session/TOTP strip replacing hard-coded filler rows
* **remote-server:** add `antigravity` (`agy`) structured history parser & live JSONL watcher reading `~/.gemini/antigravity-cli/conversation_summaries.db` and `brain/<uuid>/.system_generated/logs/transcript.jsonl` (`ToolInfo.structured_history = true`), workspace `ListFiles` and `ListCommands` E2E RPCs in `sidekick-bridge` (allowlisted workspace file search plus lean `/compact`-guaranteed core CLI built-ins merged with real `<cwd>`/`~` skills, commands, prompts, plugins, and extensions discovery), plus same-machine `HandoverSession` E2E RPC allowing users to hand over work to another live session or newly launched agent with essential source/target metadata (`source_agent`, `source_session_id`, `target_agent`, `target_session_id`, `workspace`), custom instructions, and optional recent chat/terminal context
* **remote-server:** add ChatGPT-style live streaming for `Chat` view (`SessionEvent.draft` `StreamingDraft` extracting clean incremental TUI output between user prompt submission and structured turn commit, `DefaultScreenIdleMs = 120`, SHA-256 `messageDigest` tracking across `watch.go`/`pi`/`devin` to push in-place growing assistant steps before turn completion, and auto-binding unbound session `conversation.id` in `streamMessages` via `SessionEvent.updated`), `--dev` flag on `sidekick-bridge login` to auto-approve device authorization via loopback `POST /auth/dev/login`, 4-module quiet zone on terminal ASCII QR and crisp PNG QR output (`--png`) on `sidekick-bridge enroll`, plus cached head/tail JSONL summary indexing, concurrent provider `ListHistory`, header-only `Find`, and `CleanUserPrompt`/system-prompt filtering across Codex/Claude/Pi
* **remote-android:** implement `app/android` P5 client (`:core:{protocol,noise,ansi,store,relay}` and `:app` Compose/Nav3/Hilt/ForegroundService with Noise interop vectors, dual dark/light Material 3 themes, Edge-to-Edge, local debug cleartext manifest, `@Preview` suite, Debug demo flow, real agent image thumbnail/lightbox fetching, native `MediaPlayer` inline audio player & `VideoView` fullscreen video dialog with chunked E2E `UploadMedia` attachment sending, same-machine Agent Handover sheet with source agent/session metadata + custom handover note + optional (off by default) recent context switch + direct switch to target session, native hairline terminal-workbench unslop overhaul, offline ZXing QR device scanning with inverted dark-terminal support, ChatGPT-matched typography, compact adaptive session header with animated borderless `Chat / Terminal` underline tabs, `1dp` low-elevation floating buttons, tap-blank-area dismissal, unified message Copy/Quote action row, full-row grayed-out offline devices on Home & Settings, `antigravity` (`agy`) Chat view enablement, auto-hide/scroll-summon details, quote reply / `@file` / `/` CLI command popups with live PTY `>_` fallback, and unit/UI tests)
* **remote-android:** support real-time ChatGPT-style progressive streaming in `Chat` view (`SessionEvent.draft` live Markdown rendering with smooth typewriter catch-up, inline block cursor, pulsing-free thinking status indicator, optimistic user prompt bubbles, automatic `conversation.id` late-binding/migration for new sessions, bottom-tracking auto-scroll, and live chunked streaming in Demo Preview), Debug-only local dev URL fill & `POST /auth/dev/login` sign-in button for ADB loopback debugging, high-res `ImageAnalysis` (`1280x960`), tap-to-focus, multi-binarizer + cropped ROI + MLKit fallback QR scanning and direct QR JSON paste in manual pairing, T3Code-style semantic Chat turn grouping & collapsible work-log timeline (`ChatTurnTranslator.kt` + `ModernAssistantTurn` / `TurnWorkLogCard` with command/diff/output translation), paired vs unpaired Home device separation routing unpaired bridges straight to QR pairing, non-blocking parallel Bridge/Session loading, and single non-overlapping loading indicators
* **remote-server:** give both daemons a real logging layer — `log_level`/`log_format` (text or JSON, plus `RELAY_LOG_*` overrides), request ids echoed as `X-Request-Id` and attached to every access line, `user`/`device` attribution, query redaction on `/auth/*` and enroll routes, status-based levels (5xx error, 4xx warn, static assets debug), slog-based panic recovery with stack, and WSS device connect/disconnect/handshake-failure logging
* **remote-server:** add T3Code-style native structured RPC agent runtime (`app/server/internal/runtime` for `pi --mode rpc`, `codex app-server`, `claude` stream-json control, `agy acp`, and `devin acp`) with `BACKEND_RPC`, `GetSessionConfig`/`SetSessionConfig` (live & staged model/thinking/runtime-mode switching without touching PTY/tmux), `RuntimeRequest` approvals & structured user input (`RespondRuntimeRequest`), native `InterruptTurn`, reconnect state/request replay, legacy tmux Pi sideband config sync (`sk/extensions/pi-sidekick.ts`), and comprehensive 5-agent unit + bridge tests
* **remote-android:** upgrade Chat Composer & interactive controls to T3Code Mobile architecture (`RuntimeControls.kt`, `SessionRepository.kt`, `AppViewModels.kt`, `SessionScreen.kt`) with always-accessible `ComposerConfigPill` + `SessionSettingsBottomSheet` (live model search, thinking/effort levels, and 4 runtime/permission modes operable while typing or streaming), docked `DockedApprovalCard` (with reply-to-redirect feedback) & collapsible `DockedUserInputCard`, streaming Stop button (`InterruptTurn`), and clean Chat-only view for `BACKEND_RPC` sessions
* **remote-sidekick:** deeply bind remote RPC runtime & Android client to `sidekick.nvim` — sync RPC sessions & conversation IDs bidirectionally into `state/nvim/sidekick/<sid>.json`, write native `agent-references/<id>.md` on handover, surface curated Sidekick built-in prompts in `/`, add `lua/sidekick/cli/remote_bridge.lua` + `GetWorkspaceContext` & `OpenInNvim` E2E RPCs for live Git branch/diff + Neovim active buffer/LSP diagnostics + 1-tap Neovim panel handover & tmux-to-RPC takeover, add seamless post-handover auto-switching to newly launched Neovim `mux` sessions with a quiet fallback banner (`切回手机接管` / `返回列表`) to eliminate `session not found` on stopped RPC sessions, align remote RPC permission modes with local agent defaults/configs (`pi` defaulting to `full-access` without prompts, `codex`/`claude` reading local settings, plus `default_runtime_mode`/`tool_runtime_modes` overrides and ACP auto-approve), add long-press actions on assistant turns & tool-call rows to collapse the current or all work-log chains (`收拢当前调用链路` / `收拢全部调用链路`) plus bottom collapse footer on long chains, and add `SidekickContextBar` / `WorkspaceDiffSheet` / `NvimContextSheet` + turn timer on Android
* **remote-android:** upgrade the thinking-effort selector inside `SessionSettingsBottomSheet` to a luminous AI Prism Aurora lever slider (`ThinkingEffortSlider` with obsidian-crystal knob, multi-layer glow bloom + prism shimmer, unified drag/snap gesture, haptic ratchet feedback, and per-model max-level resolution + clamping) and sync its accent color to `ComposerConfigPill`
* **cli:** add exact agent-activity detection from terminal footer markers (`sidekick.cli.status`) — `working` comes from the tool's own interrupt hint, `waiting` from permission prompts and `done` from the idle prompt footer instead of guessing from silent output; wired for every bundled tool (claude verified against 2.1.296 — `esc to interrupt` while working, the same footer without it when idle; generic interrupt hint elsewhere), with `:Sidekick cli status` dumping the scanned tail so markers can be verified against a live screen
* **remote-server & android:** support out-of-band `/btw` side questioning in Pi `--mode rpc` via `sidekick-btw` in `pi_extension.ts` (`ctx.sessionManager.getBranch()` + `ctx.modelRegistry.streamSimple`, exposed in Pi slash builtins alongside `availableThinkingLevels` reporting in `pi-sidekick.ts`), harden WSS keepalive & fast reconnect across `relayhub` (`20s/25s`), `relayclient` (outbound 20s ping + 15s max backoff), and Android (`15s` OkHttp ping + `ConnectivityManager.NetworkCallback` + `onResume` foreground reconnect), unify session screen to Chat-only UI with Enter-key newline, mid-turn Steer (`插队引导`) across Pi/Codex/Claude/ACP runtimes, and general file + WeChat/QQ/Feishu file explorer attachment uploads (`ChatFileExplorer.kt`)
* **remote-server:** add opt-in real-binary smoke tests (`SIDEKICK_SMOKE_REAL=1`) for `devin acp`, `agy acp`, `pi --mode rpc`, `codex`, and `claude` handshake wiring — catches protocol drift in real agents that mocked tests cannot (zero model quota, handshake only)

* **remote:** add phone-side background monitoring — `STREAM_NOTIFY` lightweight subscription stream (lifecycle events without message bodies or streaming drafts), a `SessionSubscriptionCoordinator` owning the union of UI content and background notify demands with per-bridge offline/online re-application, `AgentEventNotifier` turning turn-completion edges and pending approvals into system notifications (stable ids, `onlyAlertOnce`, deep links back into the session, suppressed only while that session is visibly open), relay-online-triggered session discovery plus a 3-minute loop, and a runtime `POST_NOTIFICATIONS` request on the home screen
* **remote-android:** add an execution pulse to the work log — per-activity ticking elapsed time (`运行 ./gradlew test · 45s`) derived from containing-message timestamps, static durations for completed steps, and a silence detector promoting `无新事件 X 分钟` (warning-colored spinner) when a running session produces no events for 75s
* **remote-android:** collapsed work-log summary now answers "what is it doing right now" — the current running action (`运行 ./gradlew test`) replaces the backwards-looking step counts while executing

* **remote-server:** harden bridge credential rotation against the permanent-offline failure mode — proactive refresh every few minutes independent of the websocket lifecycle (access tokens live 15min while connections live days, so reactive-only refresh let the on-disk token go stale), single-flighted rotations, adoption of newer on-disk credentials written by sibling CLI processes, and a 10-minute backoff once the server reports replay/revocation instead of hammering `/auth/token/refresh` every 2s; previously one lost rotation + a reboot replayed a consumed token, the server's family-revocation anti-theft measure nuked the whole chain, and the bridge went offline until manual database surgery

- Android: interleave chat steps instead of bundling them — assistant prose, reasoning and tool activity now render in strict emission order (Claude/ChatGPT/Cursor-style timeline) via a new `ui/AssistantTimeline.kt`, replacing the 500-line aggregate work-log card; each tool step is one line (verb, target, diff stat, duration) with its output behind a gutter, output is trimmed head+tail with an explicit "还有 N 行" instead of a silent 2400-character cut, reasoning collapses to a single anchor line, live reasoning renders inside the timeline so a streaming turn never shows an empty header, and the turn long-press menu now reports the turn's real expansion state. The composer also matches Claude's resting shape: the send button moved into the first row opposite the field and the `+ @ / model` row collapses until the field is focused, so a long model label can no longer push the send button off-screen and the idle composer is one line tall.

### Bug Fixes
- Android: render interactive questions in their true chronological position inside `AssistantTimeline` (`TurnWorkStep.Question`) and collapse answered questions into a compact expandable summary row (`AnsweredQuestionRow`), fixing the bug where answered questions popped up at the very bottom of the turn below final prose.
- CLI: stop agents getting stuck on "working" — finishing a turn (`done`/`error`/`idle`) now clears the internal working flag, so a fullscreen TUI repainting its footer (clock, token counter, status line) can no longer flip a finished agent back to `working` through the generic output path.
- CLI: match Pi's real working footer — the marker scanned for `to interrupt`, which only ever renders in Pi's expanded `/hotkeys` help, so status detection always fell back to the quiet-output heuristic; it now matches the `Working...` indicator Pi pins above the editor.
- CLI: let a resumed Pi session resolve its own lifecycle events — `pi --session-id <launched>` can resume an existing provider session, so sideband rows rebind to a different session id and the terminal (holding the launched id) never found them; both ids now index the same state.
- CLI: report Pi activity for hand-started sessions — the bundled extension only wrote sideband events when sidekick launched it, so a `pi` started from a shell fell back to guessing; it now also writes to the standard `events/` directory from Pi's auto-discovered global install, and sidekick stops passing `--extension` when that global copy is identical so events are not written twice.
- Remote sync: keep Codex's between-step narration without duplicating dual-written transcripts, and fix Antigravity step ordering & tool-result pairing — `codex.go` parses `event_msg`/`agent_message` for older Codex CLI sessions while merging adjacent identical `response_item`/`message` pairs in-place (preserving `Seq` for live watch), and `antigravity.go` emits `PLANNER_RESPONSE` prose before tool calls and pairs `GENERIC` tool outputs to their `ToolCall` `CallId` under `ROLE_TOOL`.
- Remote sync: make chat open instantly — messages are cached per session id and read straight from Room, so entering a resumed or mux-owned conversation paints the stored transcript instead of an empty placeholder while the bridge names the conversation; the tail page (60 messages) is fetched on first sync instead of the whole transcript, older pages backfill on scroll, and the forward cursor still delivers only what arrived since the cached head.
- Remote sync: add a backward cursor to `GetMessages` (`before_seq`) so clients can page into history without replaying the conversation from seq 0; `service.GetMessagesBefore`, `Registry.GetMessagesBefore` and every provider parser take it, and the live-tail runtime path is used only when no backward cursor is set.
- Android: collapse the composer to one line while idle — the field and the send affordance share the resting row, and the `+`/model/send action row only expands while typing, so a multi-line prompt keeps every control pinned to the bottom instead of floating beside the text; the model+thinking control is now a single icon and the `@`/`/` shortcut buttons are gone because typing those characters already opens the mention and command popups.
- Android: clear the prompt after a successful send — focus is dropped before the field is reset, so the IME composition can no longer re-commit the sent text back into the box.
- Android: replace the hand-written Markdown parser with the GFM AST from `org.jetbrains:markdown` 0.7.18 (`ui/MarkdownAst.kt`) — `####`–`######` headings, `+` bullets, `1)` markers, task lists, `___`/`- - -` rules, `~~~` fences, indented code and CRLF documents all render instead of leaking literal markers, tables whose separator row disagrees with the header are rebuilt as tables, `\|` inside a cell loses its backslash, relative links/autolinks become tappable, a reply interrupted by a tool call is parsed as one document so its code fence no longer breaks in half, and half-streamed markers degrade to plain text instead of raw syntax.
- CLI: fix panel tab clicks being swallowed in terminal mode — the scrollback mouse watcher opened the snapshot on winbar clicks, replacing the buffer mid-click, so only the second click switched tabs.
- CLI: make agent scrolling work for sessions sidekick creates in mux: zellij sessions record their session name up front (every `zellij -s` scroll/dump call was addressed to `nil` and failed), tmux enters copy mode before `halfpage-up/down` (`send-keys -X` fails outside copy mode), and one keypress now sends three wheel notches to natively scrolling agents.
- CLI: stop re-running resume preparation on the mux wrapper command, which appended OMP's `--extension`/`--sidekick-session-file` flags after tmux `set-option` and kept OMP from starting in tmux or zellij mux.
- Android: keep intermediate assistant prose visible in the chat body in emission order instead of folding it into the collapsed work-log timeline, so partial answers no longer vanish mid-turn.
- Android: drop the synthetic "思考中…/正在生成回复…" labels and the "本地正在输入…" pill — the model loading spinner already covers activity; genuine agent-reported statuses still display.
- Remote sync: serialize Noise encrypt+write on both ends so concurrent streaming events can no longer corrupt the ordered cipher stream (root cause of frequent desync reconnects).
- Remote sync: dispatch bridge frames concurrently with per-session ordering so a slow resume/history request no longer stalls every other RPC on the same phone connection.
- Remote sync: make start/resume/open-in-nvim/handover idempotent via semantic operation keys with in-flight sharing so client retries after timeouts never duplicate execution.
- Remote sync: resolve live conversation ownership across mux and RPC backends at resume time; phone resumes attach the existing owner (`attach_existing`) instead of duplicating the conversation while takeover still forces a fresh runtime.
- Remote sync: fail inflight RPCs fast when the relay reports the peer offline instead of waiting out the full timeout.

* **cli:** fix the agent-reference picker being invisible in practice — enumeration ran synchronous tmux/zellij/`ps` discovery (~2.8s) inside the keypress callback, so the picker opened seconds late and swallowed the user's typeahead as instant filter+confirm (only the handover-note prompt was ever seen); the root cause was `procs.env()` spawning a `ps eww` child process for *every* process even after a successful `/proc` read (~17ms each) compounded by zellij discovery resolving env before its cheap `is_proc` filter — a full sweep now costs ~60ms instead of ~2.8s, so pickers keep complete synchronous enumeration including external mux sessions, mux/terminal twins of the same agent are deduplicated, and the discovery registry no longer stamps slow snapshots as born-expired
* **remote-server:** fix cross-conversation view drift on RPC sessions — `streamMessages` no longer guesses a conversation binding from "most recently active history entry in the same cwd" for `BACKEND_RPC` sessions (the guess could bind the phone view to an unrelated local CLI conversation created in the same directory, migrating the open chat onto foreign messages); RPC sessions now always wait for the authoritative conversation id reported by the agent itself during session setup, and the recency heuristic remains only as a fallback for mux/PTY sessions that have no other source of truth, now capped to 15 minutes after subscription so arbitrary much-later activity in the same cwd cannot bind the stream (correct bindings still arrive at any time via sidekick state records)
* **cli:** remove speculative native-detection fallbacks verified as dead code — the Cursor statusLine bridge (its documented payload carries no lifecycle field; Cursor is now wired through its real `hooks.json` with `beforeSubmitPrompt`/`stop`/`sessionStart`/`sessionEnd`, and the bridge keys cursor sessions by `conversation_id`), the unmapped grok `turn_*`/`permission_*` suffix heuristics (grok is covered by hook injection), the unproduced `activity`/`status`/`state` direct-mapping branch, and OMP's unnecessary event-registration try/catch (pi's `on()` never validates or throws); the events-dir poll timer stays because it is the only pickup mechanism for out-of-directory Pi/OMP sideband files
* **remote-server:** fix Noise transport desynchronization being silently swallowed — relay no longer drops E2E ciphertext frames when a consumer is slow (closes the connection with close code 4429 instead, forcing both peers to reconnect and re-handshake fresh Noise keys), the relayhub offline broadcast race after connection replacement no longer falsely reports a reconnected device offline, and `relayclient` tears down the relay connection on transport decrypt failure or partial multi-chunk frame writes so sessions can never turn into zombies that look connected but deliver nothing
* **remote-android:** fix Noise desync recovery and background connectivity — decrypt failures now drop the broken session and force a full reconnect/re-handshake instead of being silently swallowed, `WebSocket.send()` returning false (queue full/closing) is treated as stream corruption with reconnect rather than ignored, `sendFrame` fails before encryption when the socket is already gone so sender nonces never advance untransmitted, and the foreground service again holds a timed partial `WakeLock` so the CPU cannot suspend the WSS tunnel with the screen off
* **remote-server:** replace interrupt-based fake steering with native mid-turn steer for `agy`/`devin` ACP sessions — verified against real `devin acp` that a `session/prompt` sent during an active turn is injected into the running turn with nothing cancelled (Devin changelog steering semantics; agy exposes a SteerTask RPC), so `SendPrompt` no longer cancels in-flight work; agents that reject concurrent prompts fall back to a local queue drained when the turn finishes, and user-initiated interrupt clears that queue
* **remote-android:** fix attachment upload transaction semantics — uploaded rel paths are cached on each pending attachment (server paths are content-addressed, so retries never re-upload), pending attachments survive a failed send for exact retry instead of being cleared into orphaned workspace files, and they are only cleared after the agent actually receives the message
* **remote-android:** rework chat file explorer privacy model — removed the `MANAGE_EXTERNAL_STORAGE` all-files promotion and direct hardcoded IM-path scanning, replaced with MediaStore Downloads scanning (no permissions) plus per-directory SAF tree grants (`ACTION_OPEN_DOCUMENT_TREE` with persisted permissions) handled inside the explorer sheet
* **remote-android:** finish Terminal tab removal — unified Chat-only session UI test expectations fixed (`demoPreviewFlowNavigatesToSessionAndSendsMessage`), `remote-sync-design.md`/`remote-sync-android.md` updated to document the removal of the standalone terminal view (PTY tail survives only inside the slash-command live menu)
* **remote-server:** fix resumed RPC conversations losing pre-resume history or silently becoming blank new sessions — canonical history is fully paged and seeded before agent startup (not just the first 500 messages), ACP `session/load` replay is captured only as a fallback instead of leaking into the live draft, post-resume messages continue the canonical seq, and `devin`/`agy` `session/load` plus Codex `thread/resume` failures (such as a session already open in another process) are returned to the phone instead of falling back to `session/new`/`thread/start`
* **cli:** detect agent activity for prompts typed directly into the terminal — exact footer markers no longer require the prompt to be sent through sidekick's send pipeline (the `_sidekick_working` gate now only applies to the generic quiet-output fallback), while boot-screen idle footers are suppressed until a turn was actually observed
* **cli:** detect codex permission prompts as `waiting` (`Would you like to grant these permissions?` / `Would you like to make the following edits?`)
* **cli:** stop `open_conversation` from spawning duplicate resume processes — live tmux/zellij panes running the requested conversation are now discovered and attached first (conversation matched from persisted metadata or live process capture), and the provider writer-lock preflight (codex `active_writer`/`writer_unknown`) blocks the spawn with an error instead of starting a conflicting second writer
* **remote-server & cli:** close remaining duplicate-resume races — runtime resume starts are serialized and reuse an already live RPC conversation before spawning, while `open_conversation` now tracks the asynchronous mux startup window, recognizes terminal-wrapped mux sessions through their parent instead of only the wrapper id, refreshes mux discovery before deciding, and reuses the in-flight session on rapid retries
* **remote-server:** keep relay application data flowing during mobile ping stalls — WSS data writes and ping/pong waiting now run independently, and relay logs read/write/ping endings with device context instead of silently dropping connections
* **remote-android:** clarify model switching on mux sessions — the overflow action now says “切换模型（先原生接管）” and directly starts RPC takeover when structured model configuration is unavailable instead of blindly sending `/model` into a terminal UI
* **remote-server & android:** honor Pi's exact per-model thinking-level capabilities — `thinkingLevelMap: null` now hides levels, `xhigh`/`max` remain opt-in instead of leaking from other models or model-name heuristics, legacy tmux Pi snapshots carry per-model level lists with provider-qualified model IDs, clamps choose the nearest upward level before falling back downward, and Android builds pin a JDK 21 toolchain so Gradle no longer requires a full JDK as the launcher JVM
* **remote-server & android:** fix interactive extension/agent questions stalling or failing to auto-jump across Pi plugins (`@juicesharp/rpiv-ask-user-question`, `@narumitw/pi-btw`, third-party extensions) and Codex/Claude/ACP runtimes — parse `rpiv` bracket `[header]`, option previews (`--- N. ... preview ---`), `" — "` descriptions, `"Type something."` custom inputs, and multi-select comma/semicolon lists; auto-cancel unrenderable custom `extension_ui_request` dialogs and settle non-LLM Pi slash commands (`/compact`, `/btw`, `/reload`) to prevent infinite `"思考中…"` deadlocks; update draft status on open requests; support composer feedback fallback for `USER_INPUT` on backend & Android (`SessionScreen.kt`, `AppViewModels.kt`), auto-switch to Chat / scroll-to-bottom / re-expand collapsed `DockedUserInputCard` with clickable top `pending_request_jump_banner`, display question headers/previews/progress counter with empty-submit guard, and route RPC `InteractiveQuestionCard` clicks through `RespondRuntimeRequest` instead of PTY arrow keys
* **remote-server:** replace the placeholder JSON response on `GET /auth/device/approve` with a self-contained browser device-approval page (GitHub OAuth redirect via allowlisted `/auth/device/approve` → `/auth/token/exchange` → optional TOTP → `POST /auth/device/approve`)
* **nes:** stop misplacing/duplicating lines when partially accepting edits — sibling edits are now remapped with deterministic byte/line arithmetic (`Diff.transform_pos`) instead of extmarks, which could not survive the whole-line buffer rewrite and collapsed positions onto wrong rows; single-line block hunks trim their mutation to the actually changed bytes via common affixes, remaining edits keep the precise columns of the original range instead of expanding to full lines (so they no longer overlap neighbours), pure insertion hunks can also be accepted from the line below the insertion point, and the accept-all cursor jump no longer uses the whole proposal's byte length as a column
* **remote-server:** replace PTY-to-Chat terminal scraping with dedicated per-agent native structured event translators (`app/server/internal/agentstream` for `pi`, `codex`, `claude`, `antigravity`/`agy`, and `devin`), upgrade `sk/extensions/pi-sidekick.ts` to emit native token-by-token `thinking_delta` + `text_delta` + `tool_execution_*` + `ui_prompt_start` + `agent_settled` sideband JSONL events with 40ms batch coalescing, add dedicated `InteractiveDialog` (`SessionEvent.dialog`) detection (`dialog_parser.go`) for `/model` (including clipped 80x24 viewports and empty search results), `/thinking`, `/settings`, and permission popups across all 5 agents, normalize bare slash commands (`"/model "` -> `"/model"`) on submit and pause briefly before final `Enter` in multi-key `tmux.Keys`, back off unbound `resolve()` polling to eliminate idle CPU spin, classify Claude `tool_result`-only user records as `ROLE_TOOL`, keep `StreamingDraft` active across intermediate narration + tool-calling steps, and add comprehensive 5-agent unit + Noise WSS E2E tests
* **remote-android:** unify continuous multi-step agent execution (`Thinking -> narration -> ToolCall -> ToolResult -> Thinking -> Final Answer`) into one seamless Assistant turn both live and after completion — merging active `StreamingDraft` directly into the in-progress `ModernAssistantTurn` (eliminating duplicate assistant headers/bubbles), rendering chronological `TurnWorkStep` timelines (`Thinking` / `Note` / `Activity`) inside `TurnWorkLogCard`, folding brief pre-tool narration into the work log, rendering live `StreamingDraft` `thinking`/`status`/`text` tokens instantaneously, auto-resubscribing active sessions on Noise KK reconnect, triggering native `InteractiveDialogOverlay` immediately on 1-tap `/model`/`/thinking`/`/settings` slash items and overflow menu shortcut (plus clickable `InteractiveQuestionCard` for `ask_user_question`), and skipping optimistic chat bubbles on interactive slash commands
* **remote-runtime & android:** stream real-time thinking summaries, live `PENDING`/`RUNNING` tool calls, and live partial stdout/stderr in-place across Pi/Codex/Claude/ACP runtimes (`sessionBase.updateMessage`, Codex `ThreadStartResponse` config inheritance + `summary: "detailed"` + error surfacing, and Codex tmux `agent_reasoning` adapter), while auto-expanding `TurnWorkLogCard` with `LiveThinkingBlock` and live command output previews during execution on Android
* **remote-android:** increase assistant turn speaker/model label sizing (`15sp` SemiBold + `22dp` icon) and Markdown heading hierarchy (`18/20/23sp`) above the `16sp` body prose for clearer legibility on mobile
* **remote-android:** render the expandable session title details bar as a top overlay rather than inside the Scaffold topBar so scrolling or expanding full title info never squeezes or shifts chat/terminal content
* **cli:** mark crush and copilot as `native_scroll` — both are fullscreen TUIs by default (measured `alternate_on=1`), so they own scrolling like the other fullscreen agents
* **cli:** run agy in fullscreen mode via `--settings '{"altScreenMode":"always"}'` — agy's own `/config` describes its inline renderer as "may flicker or truncate" while fullscreen is flicker-free, and since 1.5.16 fullscreen anchors the prompt bar at the bottom even on short conversations; session capture is process-file-scan based so the alternate screen breaks neither resume nor fork verification
* **cli:** run claude in fullscreen mode via `--settings '{"tui":"fullscreen"}'` — the forced `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN` inline rendering floated the input dock right below the welcome banner (measured on 2.1.332: input at row 7 of 32) while fullscreen bottom-docks it (rows 29-32); session capture is `--session-id` command-line based so the alternate screen breaks neither resume nor fork verification, and `--settings` keeps the choice self-contained rather than relying on the user's global settings.json
* **cli:** run grok and codex in their native fullscreen mode — drop the forced `--no-alt-screen` so the composer stays pinned to the panel bottom; session capture is process-file-scan based, so the alternate screen breaks neither resume nor fork verification. `codex` likewise drops `--no-alt-screen` for its native fullscreen mode — the forced inline mode floated the composer at the top of the grid (measured on 0.172: input at row 10 of 32) while fullscreen bottom-docks it
* **cli:** run pi in its native fullscreen mode — drop the forced `--tui-mode regular` so the input dock stays pinned to the bottom of the panel and slash dropdowns open right above it instead of floating mid-screen; session-id capture and fork verification already flow through the bundled extension's control file rather than the terminal scrollback, so the alternate screen breaks neither, and pi is marked `native_scroll` since it enables full mouse tracking and owns scrolling itself
* **cli:** add rich local agent handover — the reference flow (`<a-a>` / `<leader>ba` / `:Sidekick cli reference`) now prompts for a custom handover note and whether to embed a recent-output snapshot (`cli.agent_reference.context_lines`, default 100, 0 disables the prompt) after picking the source agent: the note travels in the message so the target sees it directly, the snapshot lands in the `agent-references/<id>.md` file as a point-in-time capture alongside the live query command, and cancelling either prompt aborts the handover; `sidekick.cli.agent_reference.send/create` accept `note`/`context` options for programmatic callers
* **cli:** give normal-mode paging keys back to Vim in agent terminals — `<c-f>`/`<c-b>` were hijacked as the files/buffers picker keys in both normal and terminal mode, so browsing agent history in normal mode could never use native paging (only the three-lines-at-a-time `<a-u>`/`<a-d>` fallback); the pickers are now terminal-mode-only keys, and normal mode keeps `<c-f>`/`<c-b>`/`<c-u>`/`<c-d>`/`gg`/`G` and `/` search for the full terminal scrollback
* **docs:** repair `./scripts/docs` generation — the `cli status` command had no matching `sidekick.cli.status()` method, so README regeneration aborted with `Missing method: status` before writing anything
* **cli:** keep manual panel resizes, drop `winfixwidth`/`winfixheight` so the panel and the neighbouring sidebar can be resized again, record squeezed sizes instead of springing back to the configured default, and push the panel size into the agent pty so zooming or resizing no longer leaves parts of the panel blank
* **cli:** ignore the PTY echo of a submitted prompt so sending a message no longer counts as the agent starting work
* **cli:** size the agent pty from the panel's text area (`winheight`) instead of the full window height — the panel's `winbar` occupies one grid row, so every inline CLI was handed a pty one row taller than it could paint, which pushed its last row out of view and left the input dock looking stranded mid-panel (`agy` also merged its notice text into the separator border)

### Docs

* **remote:** add unified `./scripts/update` release CLI (`--release` signed Android release APK build with R8 minification, resource shrinking, `arm64-v8a` / `zh,en` filtering, and `apksigner` verification), bespoke Twin-Monolith adaptive Android launcher icon (`ic_launcher`), Android release signing Gradle config, `deploy-relay` Make target, and `app/docs/update-workflow.md` standardizing Android APK, local bridge, and `jdserver` relay updates (linked from `AGENTS.md`)
* **remote-server:** document the `/admin/ui` console, its redirect allowlist, and the static-export constraints in `app/docs/remote-sync-server.md` §5.6
* **remote:** add remote-sync design docs under `app/docs/` (master spec including E2E image/video/audio media transfer design §3.5 + Go server + Android stack docs)

## [2.3.0](https://github.com/folke/sidekick.nvim/compare/v2.2.0...v2.3.0) (2026-03-20)


### Features

* **config:** ctrl+x now blurs instead of another hide ([122c1ca](https://github.com/folke/sidekick.nvim/commit/122c1ca62fa27b4c2213879bbb04d890a16468ce))


### Bug Fixes

* **cli:** scroll fullscreen alternate-screen agents by injecting synthetic SGR mouse-wheel events into the mux pane (`zellij action write` / `tmux send-keys -H`) — alt-screen content has no scrollback by definition, so native-scroll tools (claude/codex/grok/pi/crush/opencode/agy/copilot) receive wheel input they can act on themselves, while inline-rendered tools keep using the mux scroll layer

* **cli:** make agent-output scrolling universal in mux sessions — the scroll actions (`<a-u>`/`<a-d>`) on mux-backed terminals now drive the multiplexer's own scroll layer (zellij `action half-page-scroll-*`, tmux copy-mode `halfpage-*`) instead of scrolling the nvim buffer, which never held mux scrollback because attach clients render in the alternate screen; scrolling now works for every agent regardless of native-scroll support or fullscreen rendering, and no longer requires leaving terminal mode

* **cli:** fix mux scrollback being unavailable on zellij — revive the commented-out pane dump against modern zellij (`dump-screen --full --ansi` on 0.41+, verified 2554 scrollback lines with ANSI colors in ~27ms, on par with tmux `capture-pane`; plain-text fallback for older versions), so `<a-u>`/`<a-d>` scrolling and scrollback snapshots now work for zellij-backed agents whose tools do not scroll natively (omp/devin); note `Alt j/k` can never scroll in zellij — those are `MoveFocus` bindings and a no-op in single-pane layouts, use sidekick scroll keys or zellij `Ctrl+s` scroll mode

* **cli:** incorrect range when on same row. Closes [#186](https://github.com/folke/sidekick.nvim/issues/186). Fixes [#184](https://github.com/folke/sidekick.nvim/issues/184) ([ff8ef47](https://github.com/folke/sidekick.nvim/commit/ff8ef479ff6b2f560cfbca0d8b4b8b4593969ab0))
* **docs:** update Claude installation instructions ([#255](https://github.com/folke/sidekick.nvim/issues/255)) ([43c7a11](https://github.com/folke/sidekick.nvim/commit/43c7a11b397afc7cc3c14113a52811a0d32ef6bf))

## [2.2.0](https://github.com/folke/sidekick.nvim/compare/v2.1.0...v2.2.0) (2026-03-20)


### Features

* **agents:** add pi agent ([#247](https://github.com/folke/sidekick.nvim/issues/247)) ([7e9da9b](https://github.com/folke/sidekick.nvim/commit/7e9da9b12a5da46c6abd57ebf650e9d32c483ce7))
* **nes:** set `nes.diff.show = "cursor"` to only show nes diffs at the cursor. Closes [#266](https://github.com/folke/sidekick.nvim/issues/266) ([b1568d3](https://github.com/folke/sidekick.nvim/commit/b1568d37ca0842eb772c86b3e9f214d075bfbf8d))
* **terminal:** add files/buffers inline with spaces from picker. Closes [#133](https://github.com/folke/sidekick.nvim/issues/133) ([e743ac7](https://github.com/folke/sidekick.nvim/commit/e743ac74b90826d0b3a33f44c9906baa306e46b9))
* **terminal:** make re-entering terminal/normal mode more sensible ([9eb6530](https://github.com/folke/sidekick.nvim/commit/9eb653079f9055fe62ff63e918c36c7c4c92e0a9))


### Bug Fixes

* **codex:** update deprecated search option ([#166](https://github.com/folke/sidekick.nvim/issues/166)) ([88cb6dd](https://github.com/folke/sidekick.nvim/commit/88cb6dd487ddf35134987654eec91e20fddc1e54))
* **config:** remove web search option from codex command ([#257](https://github.com/folke/sidekick.nvim/issues/257)) ([f8b4f58](https://github.com/folke/sidekick.nvim/commit/f8b4f58c3b8b2cf8ddffa8d6c23b95c9010ae158))
* **config:** update codex search option ([#167](https://github.com/folke/sidekick.nvim/issues/167)) ([c302dba](https://github.com/folke/sidekick.nvim/commit/c302dbaf0fcbde909838b296719bbf84e3db6e20))
* **nes:** correct inline diff artifact when appending to end of line ([#250](https://github.com/folke/sidekick.nvim/issues/250)) ([f95ba54](https://github.com/folke/sidekick.nvim/commit/f95ba541970c41a631d480062afedb0ebc455e19))
* **nes:** never process cancelled (or out of order) requests ([f8eac10](https://github.com/folke/sidekick.nvim/commit/f8eac1017ee6a13b9b9a827ca7708b52c00c1e72))
* **opencode:** Use alt+p instead of ctrl+p. Fixes [#175](https://github.com/folke/sidekick.nvim/issues/175) ([a6fe80f](https://github.com/folke/sidekick.nvim/commit/a6fe80fc9d0a1db2bb7a55e8f313ed9e17282e3e))
* **terminal:** ready check should not fail if cli window is closed. Fixes [#252](https://github.com/folke/sidekick.nvim/issues/252) ([6b69c42](https://github.com/folke/sidekick.nvim/commit/6b69c42031950164b208b1abf78018ab4a86cdec))
* **treesitter:** dont use treesitter stringbuffers ([317ada1](https://github.com/folke/sidekick.nvim/commit/317ada137f2b34cccc872b68f0a29d987cbce438))

## [2.1.0](https://github.com/folke/sidekick.nvim/compare/v2.0.0...v2.1.0) (2025-10-23)


### Features

* **cli:** added snacks picker action to send files with sidekick. Closes [#134](https://github.com/folke/sidekick.nvim/issues/134) ([96b84ff](https://github.com/folke/sidekick.nvim/commit/96b84ff4fca047dd561219e92060c5a16d4a6e20))
* **cli:** added snacks/telescope/fzf-lua pickers for selecting files/buffers to send ([0da0e16](https://github.com/folke/sidekick.nvim/commit/0da0e16089d62b882d2a7b2d8c9809a6185bf644))
* **cli:** added terminal keymaps `<c-f>` to select files and `<c-b>` to select buffers to send. ([c827ad2](https://github.com/folke/sidekick.nvim/commit/c827ad2826bd7fe444cddae8474e0bfe05ad3d93))
* **diagnostics:** diagnostics will now use the visual selection if needed. Closes [#146](https://github.com/folke/sidekick.nvim/issues/146) ([fb0cbaa](https://github.com/folke/sidekick.nvim/commit/fb0cbaa700006edc3318a026a14adb03f41d99a5))
* **snacks:** make `vim.ui.select` snacks options configurable. Closes [#149](https://github.com/folke/sidekick.nvim/issues/149) ([7568825](https://github.com/folke/sidekick.nvim/commit/756882545e4fcb50185e3089ee77a67706951139))
* **status:** added cli status to be used in statuslines. Closes [#143](https://github.com/folke/sidekick.nvim/issues/143) ([e291b6b](https://github.com/folke/sidekick.nvim/commit/e291b6b3cc66abf04c120e50a502e18323dfedd2))
* **terminal:** smarter way to determine that the cli tool is ready to accept input. Closes [#150](https://github.com/folke/sidekick.nvim/issues/150) ([04265f7](https://github.com/folke/sidekick.nvim/commit/04265f7c1419bfcbb3b98b6d99bd3f5bd9cebd9b))


### Bug Fixes

* **cli.loc:** allow row/col to be `nil` ([bb87f41](https://github.com/folke/sidekick.nvim/commit/bb87f419dd56a7fabe0de017e18ace243a2d7aee))
* **cli.picker:** do the stop/start insert dance to keep pickers / terminals happy ([9941a1c](https://github.com/folke/sidekick.nvim/commit/9941a1cf4eb7ca1cb9c155207a4249ff45e6123d))
* **cli.status:** schedule detach event to prevent loop. Closes [#144](https://github.com/folke/sidekick.nvim/issues/144) ([9390cb7](https://github.com/folke/sidekick.nvim/commit/9390cb72de62e6ae27dbd98dfda32059662290f1))
* **cli:** use filter options for send. Closes [#138](https://github.com/folke/sidekick.nvim/issues/138) ([d0ee1ef](https://github.com/folke/sidekick.nvim/commit/d0ee1ef6a8257d8b66be66a5797ae6451385ea0b))
* **nes.edit:** add buffer validation before accessing position ([#147](https://github.com/folke/sidekick.nvim/issues/147)) ([2cb7359](https://github.com/folke/sidekick.nvim/commit/2cb7359b0908f52dd07ee8200f904ccf975f7679))
* **nes:** ModeChanged: *:n -&gt; i:n, so only when leaving insert to normal mode. Closes [#151](https://github.com/folke/sidekick.nvim/issues/151) ([9e29145](https://github.com/folke/sidekick.nvim/commit/9e29145965b138d65f3d071663b1313f881d3d39))
* **opencode:** opencode implements scrolling natively, so don't use scrollback there. See [#152](https://github.com/folke/sidekick.nvim/issues/152) ([d9e1fa2](https://github.com/folke/sidekick.nvim/commit/d9e1fa2124340d3337d1a3a22b2f20de0701affe))
* **scrollback:** focus issues with other terminals entering/leaving like fzf-lua ([ff55eb3](https://github.com/folke/sidekick.nvim/commit/ff55eb3015d2b4250886d09bea777219179ab61b))
* **status:** show correct signin command when lsp is from `copilot.lua` ([09ebeb4](https://github.com/folke/sidekick.nvim/commit/09ebeb40d964a64b78743c1a051c557a038e7c17))
* **terminal:** better tracking of terminal mode when entering/leaving the sidekick window ([22a6326](https://github.com/folke/sidekick.nvim/commit/22a632665774961a8039eb5f5ff02835728f26d2))
* **terminal:** enbable/disable cursorline when in normal/terminal mode in the sidekick window ([83b6815](https://github.com/folke/sidekick.nvim/commit/83b6815c0ed738576f101aad31c79b885c892e0f))
* **terminal:** fckup with scrollback ([cbbf53b](https://github.com/folke/sidekick.nvim/commit/cbbf53b7ecad1cdf3a3daa5a22506b9349696e45))
* **terminal:** handle closing the last window. Closes [#124](https://github.com/folke/sidekick.nvim/issues/124) ([99824c2](https://github.com/folke/sidekick.nvim/commit/99824c2b63d547a1fd90e24fa9e8fb648382645d))
* **terminal:** increase initial send delay when opening the terminal. Closes [#150](https://github.com/folke/sidekick.nvim/issues/150) ([e98008f](https://github.com/folke/sidekick.nvim/commit/e98008f9dcb504b745e465169196e1e1b26028da))
* **terminal:** only use scrollback buffer when needed ([9d9d8cc](https://github.com/folke/sidekick.nvim/commit/9d9d8cca622d12d81c58cd10b51a428e2fc2cdd7))

## [2.0.0](https://github.com/folke/sidekick.nvim/compare/v1.3.0...v2.0.0) (2025-10-17)


### ⚠ BREAKING CHANGES

* **config:** changed the default keymaps. Please check the updated documentation and example mappings

### Features

* **cli.claude:** transform line ranges to a format Claude can understand. Closes [#59](https://github.com/folke/sidekick.nvim/issues/59) ([4a492da](https://github.com/folke/sidekick.nvim/commit/4a492da6e863d06b15e887be97dd43c50b76f11d))
* **cli.select:** better distinction between attaching to terminal/external ([48d0bf6](https://github.com/folke/sidekick.nvim/commit/48d0bf66459f2fab8d917fea961bbe95c5d829c1))
* **cli:** `close()` on an external session, now detaches from that session. Closes [#98](https://github.com/folke/sidekick.nvim/issues/98) ([d2e6c64](https://github.com/folke/sidekick.nvim/commit/d2e6c6447e750a5f565ae1a832f1ca7fd8e6e8dd))
* **cli:** added `<c-q>` to hide in normal mode, so from terminal double `<c-q>` will hide ([358804c](https://github.com/folke/sidekick.nvim/commit/358804c71cd988b1ce7efc7a91e3d265df530a83))
* **cli:** added health checks and optional reqs to the docs for `lsof` and `ps`. Fixes [#89](https://github.com/folke/sidekick.nvim/issues/89) ([d403ec3](https://github.com/folke/sidekick.nvim/commit/d403ec3e695e17859e03aa0e6b4fe865140f7155))
* **cli:** added some config option validation ([c236b38](https://github.com/folke/sidekick.nvim/commit/c236b389819a3a11ada7234cd2a7a1be358b0785))
* **cli:** added terminal navigation with `<c-hjkl>`. Only mapped when not a float and a window in the dir exists. See [#51](https://github.com/folke/sidekick.nvim/issues/51) ([b48e177](https://github.com/folke/sidekick.nvim/commit/b48e177b20aeb422d3ea6838d8f2ca985ee6a21a))
* **cli:** deduplicate cli tool sessions. Closes [#92](https://github.com/folke/sidekick.nvim/issues/92) ([e5bcf17](https://github.com/folke/sidekick.nvim/commit/e5bcf171b13a99e53a8ac6b584baebf7c435584a))
* **cli:** handle special filenames for Claude, Gemini, Qwen. Fixes [#130](https://github.com/folke/sidekick.nvim/issues/130) ([19b5985](https://github.com/folke/sidekick.nvim/commit/19b59854782837430ae297ed4690660b7aa254d5))
* **config:** changed the default keymaps. Please check the updated documentation and example mappings ([6608705](https://github.com/folke/sidekick.nvim/commit/6608705fc6bd949efafbdeca879c63a5f933730c))
* **context:** you can now use context fallbacks like `{function|line}` ([076147a](https://github.com/folke/sidekick.nvim/commit/076147a6046836955712dcfc2702fc02c66684c9))
* **copilot:** allow configuring minimum level for copilot LSP messages ([4b6750b](https://github.com/folke/sidekick.nvim/commit/4b6750bb5218c0d8be2f006e41894a1655b1dd27))
* **opencode:** add pid to external opencode sessions ([3d9d519](https://github.com/folke/sidekick.nvim/commit/3d9d519c90a2a071f56067a750840e6113359480))
* **terminal:** much better scrollback buffer. no flickering and should work in all modes ([3aa2fe5](https://github.com/folke/sidekick.nvim/commit/3aa2fe5d54f084cbfae591623f50cb8833a17f76))
* **terminal:** restore normal/terminal mode when entering the sidekick window ([50c40d5](https://github.com/folke/sidekick.nvim/commit/50c40d52bf9e9f6aad0c0071fd44cc283ababf92))
* **terminal:** switch to scrollback when doing mouse scroll ([0dd3c3b](https://github.com/folke/sidekick.nvim/commit/0dd3c3bc4547b840f00fb2857e501d1efb254bf5))
* **tmux:** entering normal mode in a tmux terminal, now loads the whole tmux scrollback ([a453f76](https://github.com/folke/sidekick.nvim/commit/a453f76615bb49a1fbd25151a2229708a5187939))
* **tmux:** some tools won't process input if they don't have focus, so tools can now set `mux_focus = true` ([41dec4d](https://github.com/folke/sidekick.nvim/commit/41dec4dcdf0c8fe17f5f2e9eeced4645a88afb0d))
* **tool:** tools can now further format text before it's sent. See [#130](https://github.com/folke/sidekick.nvim/issues/130), see [#59](https://github.com/folke/sidekick.nvim/issues/59) ([28f8a07](https://github.com/folke/sidekick.nvim/commit/28f8a07a236dd0dea60942b3996465ddd29b770d))
* **util:** weak ref util method ([8036aea](https://github.com/folke/sidekick.nvim/commit/8036aeac392666e1b39d6c664f1741e813f74d49))


### Bug Fixes

* **cli.prompt:** proper way of rendering templates with highlights ([30b7b9e](https://github.com/folke/sidekick.nvim/commit/30b7b9ef72a1d78fbabf5484f4dc33adc3abb7d1))
* **cli.select:** sort terminal sessions before external sessions ([c487d53](https://github.com/folke/sidekick.nvim/commit/c487d532ed9245ddaaba0ef233e1a36565a38c78))
* **cli.state:** allow creating new sessions for tools that have only external sessions ([c588efb](https://github.com/folke/sidekick.nvim/commit/c588efbba7651446aaf767c1c7455804b30ad0e8))
* **cli:** allow sending a newlline `msg="\n"` ([fc0067a](https://github.com/folke/sidekick.nvim/commit/fc0067a2ee8c40188744e67c55d8e6c0b92fc8a4))
* **cli:** don't send empty messages ([63f626c](https://github.com/folke/sidekick.nvim/commit/63f626cd4490d61852009ea306dfb12845a412c3))
* **location:** different format that should work for most cli tools. Closes [#59](https://github.com/folke/sidekick.nvim/issues/59) ([d570e1f](https://github.com/folke/sidekick.nvim/commit/d570e1f83bf2a19e6c1fad5de9b1b07beb54b67d))
* **nes:** added triggerKind. Maybe that's needed for nes? ([e535808](https://github.com/folke/sidekick.nvim/commit/e5358082b1c58608d3ed1260f7c4f9841b632ae6))
* **nes:** better didFocus tracking ([3669eae](https://github.com/folke/sidekick.nvim/commit/3669eae4354f9fdd479ff285877f610bb95dfdd5))
* **nes:** don't clear NES on `TextChanged` or `BufWritePre`. Closes [#91](https://github.com/folke/sidekick.nvim/issues/91) ([32fa55c](https://github.com/folke/sidekick.nvim/commit/32fa55c1ad2d391b577f3c667364284937b5cb0c))
* **nes:** don't process unloaded buffers. Closes [#86](https://github.com/folke/sidekick.nvim/issues/86) ([620adf0](https://github.com/folke/sidekick.nvim/commit/620adf034a21e08ac569523cc478caf375eaa24c))
* **nes:** exec nes commands AFTER edits have been applied ([80d1604](https://github.com/folke/sidekick.nvim/commit/80d1604f7081cb6f72f6985af133dced8db5c5a8))
* **nes:** skip old edits early ([8395007](https://github.com/folke/sidekick.nvim/commit/839500723b578984ed6e4975b3302c8267784e81))
* **nes:** textDocument/didFocus ([b7085d7](https://github.com/folke/sidekick.nvim/commit/b7085d79df9efb9f8be5ca4a65d771b163d7d34c))
* **nes:** trigger on `ModeChanged *:n` instead of `InsertLeave`. See [#125](https://github.com/folke/sidekick.nvim/issues/125) ([abbd051](https://github.com/folke/sidekick.nvim/commit/abbd05132d88e2966016e40d2184bcc930ccbc48))
* **opencode:** check that open server is actually from an opencode process. Closes [#87](https://github.com/folke/sidekick.nvim/issues/87) ([cb8485a](https://github.com/folke/sidekick.nvim/commit/cb8485afa3be2221f06c66abcebff053572c2644))
* **procs:** handle case where `USER` is not set. Closes [#82](https://github.com/folke/sidekick.nvim/issues/82) ([01f89b7](https://github.com/folke/sidekick.nvim/commit/01f89b748349982906c65de3685a9fb7444c8748))
* **q:** filer procs on qchat instead of `q`, which seems to be the actual binary. Closes [#80](https://github.com/folke/sidekick.nvim/issues/80) ([4b65b8a](https://github.com/folke/sidekick.nvim/commit/4b65b8ad7e5e7e91e3db24a9061c6eb561fe2fd4))
* **qwen:** set `mux_focus = true` since qwen doesnt process input if unfocused. Fixes [#104](https://github.com/folke/sidekick.nvim/issues/104) ([c262b25](https://github.com/folke/sidekick.nvim/commit/c262b25be46de67b96ca38c005a97d7091025818))
* **sessions:** load tools during session setup, since thet may register session backends (like opencode) ([c7761eb](https://github.com/folke/sidekick.nvim/commit/c7761eb382af14e220933ad50cf23c559dfb3815))
* **status:** always return `nil` when copilot status is disabled in config ([f908fec](https://github.com/folke/sidekick.nvim/commit/f908fec933fe3e5ad3c31fb3ed7fb48fee232a44))
* **terminal:** allow auto split width/height ([#111](https://github.com/folke/sidekick.nvim/issues/111)) ([03cf9fb](https://github.com/folke/sidekick.nvim/commit/03cf9fbe5fe23d4aeea981d62790ef54e307017e))
* **terminal:** better handling of crlf for send. See [#119](https://github.com/folke/sidekick.nvim/issues/119) ([7185e08](https://github.com/folke/sidekick.nvim/commit/7185e0863ba9f533b39d699243ee65c2f16062af))
* **terminal:** blur on hide ([81b2a85](https://github.com/folke/sidekick.nvim/commit/81b2a85543c5fd7fd19ce29169c99665e672c666))
* **terminal:** cleanup scrollback buffer ([9ef38db](https://github.com/folke/sidekick.nvim/commit/9ef38db6ea49fe04e2d237027e60cb96fe66af44))
* **terminal:** don't error when it's the last window and hiding. Closes [#124](https://github.com/folke/sidekick.nvim/issues/124) ([cab3ec4](https://github.com/folke/sidekick.nvim/commit/cab3ec49b751ad8aa3e1c743380accfe8f0798e8))
* **terminal:** keymap rhs fallback to rhs string ([2b644f0](https://github.com/folke/sidekick.nvim/commit/2b644f007ff59e9407ca8a12a400bcd896c1b096))
* **terminal:** no need to check for mouse scroll when we're not in terminal mode ([b52c3be](https://github.com/folke/sidekick.nvim/commit/b52c3beb608ae21079ac3800925e11a972cb76d9))
* **terminal:** only show scrollback when entering normal mode and the terminal window is current. Closes [#106](https://github.com/folke/sidekick.nvim/issues/106) ([1e03666](https://github.com/folke/sidekick.nvim/commit/1e036668600fc339fb69b406bab7227fdec668a2))
* **terminal:** remove padding since it causes issues with terminal reflow (Neovim bug) ([cc32068](https://github.com/folke/sidekick.nvim/commit/cc320688ed6015508f7b72a2770581e47ad972f6))
* **terminal:** safer way of entering terminal mode from scrollback buffer ([#129](https://github.com/folke/sidekick.nvim/issues/129)) ([2195213](https://github.com/folke/sidekick.nvim/commit/2195213ba29be1a5178e502076c1102958bd7283))
* **terminal:** safer way of entering terminal mode from scrollback buffer. Closes [#103](https://github.com/folke/sidekick.nvim/issues/103) ([0bc6f88](https://github.com/folke/sidekick.nvim/commit/0bc6f884ae4d807f5414b70d51a34fb813f588f9))
* **terminal:** scroll to last line in normal mode. Closes [#101](https://github.com/folke/sidekick.nvim/issues/101) ([69eb7b7](https://github.com/folke/sidekick.nvim/commit/69eb7b736798af9d382f1fc67df88e0450cf1529))
* **terminal:** send all text in one chunk with nvim_paste. Fixes [#119](https://github.com/folke/sidekick.nvim/issues/119). Fixes [#118](https://github.com/folke/sidekick.nvim/issues/118) ([ca97ecd](https://github.com/folke/sidekick.nvim/commit/ca97ecd0cface9913f942e3424aca767c6720445))
* **terminal:** use `nvim_paste` instead of `nvim_chan_send` to better simulate user input. Closes [#110](https://github.com/folke/sidekick.nvim/issues/110) ([cebcd44](https://github.com/folke/sidekick.nvim/commit/cebcd4415dc73e3713162e4ea317a6e91312f1a8))
* **terminal:** use nvim_put directly to paste into the terminal ([bed1d65](https://github.com/folke/sidekick.nvim/commit/bed1d65385e33bb0eae3fa4163b97606f2e4d8dc))
* **text:** handle empty virtual lines ([98a33eb](https://github.com/folke/sidekick.nvim/commit/98a33eb8c3550d4755570a2372e8cc573044711b))
* **tmux:** use `paste-buffer` with the `-r` flag to preserve newlines. Fixes [#93](https://github.com/folke/sidekick.nvim/issues/93) ([2fdc4d4](https://github.com/folke/sidekick.nvim/commit/2fdc4d482326035d9c5fe03f32ebeef84b63142c))
* **zellij:** attach to existing isolated session ([9deb771](https://github.com/folke/sidekick.nvim/commit/9deb7716ca1a60fa0644cbee10681ac9772f2c38))
* **zellij:** zellij:create -&gt; zellij:start ([4bd0df2](https://github.com/folke/sidekick.nvim/commit/4bd0df2694464b5fbe13a224bb5409f97e0af860))


### Performance Improvements

* **nes:** only send didFocus events for regular buffers and if different ([39a1638](https://github.com/folke/sidekick.nvim/commit/39a16381ef711a4e6ac6f95f4ba1297365889fef))
* **terminal:** only load scrollback buffer when needed ([628c3d0](https://github.com/folke/sidekick.nvim/commit/628c3d001e8697debdbd36dfed6441e7fe6fffc5))

## [1.3.0](https://github.com/folke/sidekick.nvim/compare/v1.2.0...v1.3.0) (2025-10-08)


### Features

* **context:** added quickfix context provider in CLI prompts ([#61](https://github.com/folke/sidekick.nvim/issues/61)) ([6c24d47](https://github.com/folke/sidekick.nvim/commit/6c24d47646ad3191a425bf646c0fe9396805d10a))
* **context:** added treesitter context `class`, `function`. You can add more in your config. ([8fb70e0](https://github.com/folke/sidekick.nvim/commit/8fb70e025a3dfd144944be7a1fa74b2af0e0f07d))
* **mux:** default to `tmux`, unless running inside a `zellij` session ([2110966](https://github.com/folke/sidekick.nvim/commit/2110966b5a2b76cb187b9bf80e23dd0b5327c8c7))
* **session:** attach to running tools in other tmux sessions ([#74](https://github.com/folke/sidekick.nvim/issues/74)) ([1de752c](https://github.com/folke/sidekick.nvim/commit/1de752c7c098e587928b193299c8a259f3499533))
* **tmux:** notify when starting a cli tool in a new window. ([c3d7572](https://github.com/folke/sidekick.nvim/commit/c3d7572c2dc0bb3d108debda5736c30909133433))
* **util:** Util.emit ([b0f3762](https://github.com/folke/sidekick.nvim/commit/b0f37629ac424cbde37d97066402506ea14dc1fa))


### Bug Fixes

* **cli:** fix insert mode for prompt action. Closes [#50](https://github.com/folke/sidekick.nvim/issues/50) ([8ebbd75](https://github.com/folke/sidekick.nvim/commit/8ebbd7578bcdd345b81ab0d3e6776133d6b0d140))
* **cli:** open cli window when started. Closes [#78](https://github.com/folke/sidekick.nvim/issues/78) ([b3560df](https://github.com/folke/sidekick.nvim/commit/b3560df49bd0a6d02a404a7a3ec8c57507861a3f))
* **cli:** properly propagate tool filter for show/toggle/focus. Closes [#57](https://github.com/folke/sidekick.nvim/issues/57) ([bc44db0](https://github.com/folke/sidekick.nvim/commit/bc44db09bbd5bd18551273d9349582b6e0f24bbc))
* **copilot-cli:** exclude copilot-language-server procs. Closes [#75](https://github.com/folke/sidekick.nvim/issues/75) ([ce85284](https://github.com/folke/sidekick.nvim/commit/ce852849344f3ef0410d2b3f6e5465819603e41f))
* **mux:** shorter session names. Fixes [#56](https://github.com/folke/sidekick.nvim/issues/56) ([a4e62ce](https://github.com/folke/sidekick.nvim/commit/a4e62cef32b6404bcbe4ef568d8a9d206b3cdaa8))
* **opencode:** onlny attach to existing opencode sessions on non-windows. Closes [#76](https://github.com/folke/sidekick.nvim/issues/76) ([063457e](https://github.com/folke/sidekick.nvim/commit/063457e154693ed532fb3c440b31066dde4d06b5))
* **opencode:** set back to system theme, since it is still not working for some ([b2818ec](https://github.com/folke/sidekick.nvim/commit/b2818ec5edffe061ce10ec3ca19c9896e418b32f))
* **session:** add optional detach() for session backends ([3aa531e](https://github.com/folke/sidekick.nvim/commit/3aa531e449965f5455b203c8356eb2f4e430adee))
* **session:** added detach ([7e88fa5](https://github.com/folke/sidekick.nvim/commit/7e88fa5672c4288c61548fe43e004dcd25ca4f84))
* **sessions:** better attached session tracking ([eaa7592](https://github.com/folke/sidekick.nvim/commit/eaa759204325abe4444a431517bb1ab697eadf0e))
* **state:** metatable to always get latest state through getters ([e0b32f5](https://github.com/folke/sidekick.nvim/commit/e0b32f59f2e03d0d67c0897c344a7d46f5d56e6a))
* **terminal:** use `exepath()` on windows. See [#53](https://github.com/folke/sidekick.nvim/issues/53) ([c307316](https://github.com/folke/sidekick.nvim/commit/c307316f77d80fbe92bd571c59ce1868703fe411))
* **terminal:** use shell on windows for jobstart when cmd is not an exe. See [#53](https://github.com/folke/sidekick.nvim/issues/53) ([3f1ccba](https://github.com/folke/sidekick.nvim/commit/3f1ccba5277417388a81598a4b7f08db849f29f7))
* **test:** treesitter woes in tests ([af931db](https://github.com/folke/sidekick.nvim/commit/af931dbda2efb19777810955c4563a6d0ce3201a))
* **tmux:** add detach-on-destroy option to tmux sessions ([#67](https://github.com/folke/sidekick.nvim/issues/67)) ([c525b13](https://github.com/folke/sidekick.nvim/commit/c525b1325b801b12f725ab4f2ae07b30676bdf54))
* **tmux:** set tool env vars. Closes [#62](https://github.com/folke/sidekick.nvim/issues/62) ([e869205](https://github.com/folke/sidekick.nvim/commit/e869205ff05a8defec31175e0f7f8f923e13cde6))
* **tmux:** use load-buffer instead of set-buffer to prevent issues with non-escaped text ([de62ed1](https://github.com/folke/sidekick.nvim/commit/de62ed1804897028cd3b0467f10d8f41dc8996db))

## [1.2.0](https://github.com/folke/sidekick.nvim/compare/v1.1.0...v1.2.0) (2025-10-02)


### Features

* added `:Sidekick` command ([2f17d6b](https://github.com/folke/sidekick.nvim/commit/2f17d6bdf245381149b2515401a37ee67364904f))
* **cli.prompts:** when viewing the prompt select with snacks, you can copy with `<c-y>` and `y` in insert/normal mode ([f2098d9](https://github.com/folke/sidekick.nvim/commit/f2098d978dbf19a64283ebe98c901cae8c986960))
* **cli:** added Amazon Q ([e84c5d0](https://github.com/folke/sidekick.nvim/commit/e84c5d0df454ded38d6cd1982c8f689ebdde8b4e))
* **cli:** added proper multi-session management. you can now also resume mux sessions from other directories ([605c26b](https://github.com/folke/sidekick.nvim/commit/605c26b72eca9e310a67cb3ab8a4feaae4ca416f))
* **cli:** allow dynamic terminal configuration. Closes [#25](https://github.com/folke/sidekick.nvim/issues/25) ([6b265fa](https://github.com/folke/sidekick.nvim/commit/6b265faa39a182fb3fe0e92166232a330ed26d60))
* **cli:** allow overriding/adding keymaps per tool ([6def9f4](https://github.com/folke/sidekick.nvim/commit/6def9f4b1ae681c9b71c6ac054a67c0fe9773a4c))
* **cli:** lots of prompt/context improvements ([8a1f761](https://github.com/folke/sidekick.nvim/commit/8a1f76109b0a126a304151d64b540a7392ee08a7))
* **cli:** rework prompts/context and sending ([75b1897](https://github.com/folke/sidekick.nvim/commit/75b189707d087e8b142b10fd5dec8be03ef23ff4))
* **config:** added aider ([5144187](https://github.com/folke/sidekick.nvim/commit/514418756189083767177099d85768d72c21f103))
* **context:** lots of improvements to context including visual selection and proper previews ([7877322](https://github.com/folke/sidekick.nvim/commit/78773228c05461f40737680177de695e579b1ace))
* **health:** added extra checks for duplicate Copilot LSP servers ([0b89f04](https://github.com/folke/sidekick.nvim/commit/0b89f04999065e8917eb480c9243a70e7ccdf147))
* **nes:** added enable/disable/toggle for NES ([2d280e9](https://github.com/folke/sidekick.nvim/commit/2d280e931e02a44cb65c35d58ae42f55538866bc))
* **nes:** disable nes fully when `enabled=false` ([11428c1](https://github.com/folke/sidekick.nvim/commit/11428c1e9890056136329dd4c0451dcb81feb830))
* **nes:** trigger SidekickNesShow and SidekickNesHide after update. Closes [#19](https://github.com/folke/sidekick.nvim/issues/19) ([302cec7](https://github.com/folke/sidekick.nvim/commit/302cec770ca0a4b7dfafd7879034d33320592b33))
* **terminal:** added full support for split / float layouts ([c93c0cb](https://github.com/folke/sidekick.nvim/commit/c93c0cbc2177a0eef19cf81adfe20329e4a90e83))
* **terminal:** set `ft=sidekick_terminal` ([03366cc](https://github.com/folke/sidekick.nvim/commit/03366ccdcb9a58c140ad1c68c0da644d5d264f2f))
* **tmux:** disable status bar in sidekick window ([#42](https://github.com/folke/sidekick.nvim/issues/42)) ([832165b](https://github.com/folke/sidekick.nvim/commit/832165bf84f40e3dd3a86c8d66835903e036013f))
* **tmux:** pass custom config file including user's config with a disabled status bar. Closes [#36](https://github.com/folke/sidekick.nvim/issues/36) ([6f06163](https://github.com/folke/sidekick.nvim/commit/6f0616359540fcbfa5cf2ae88cbdf2a028331a86))
* **tools:** added crush ([d6e25f3](https://github.com/folke/sidekick.nvim/commit/d6e25f370f9fd969158b40094bcbe7b75a776623))


### Bug Fixes

* **cli.context:** don't add a location for non-file buffers ([d72c611](https://github.com/folke/sidekick.nvim/commit/d72c611aa37b24d8ad401c4029d8946e27f53475))
* **cli.context:** get the correct buffer for providing context ([754ee76](https://github.com/folke/sidekick.nvim/commit/754ee7640ba32ce0e2350a3604ac85ea00865f45))
* **cli.context:** lastused sorting ([c448bb2](https://github.com/folke/sidekick.nvim/commit/c448bb2bd11fb1aaabd291eafe9759dc214c792e))
* **cli.crush:** use `<a-p>` for prompt instead of `<c-p>` for crush, since it's needed for its own functionality. Fixes [#17](https://github.com/folke/sidekick.nvim/issues/17) ([efbce7a](https://github.com/folke/sidekick.nvim/commit/efbce7a7110f7aa1592ab875fde7f724094bf3a7))
* **cli.prompts:** don't show empty rendered prompts in select ([d930586](https://github.com/folke/sidekick.nvim/commit/d930586085c970fe58356c2da9462572bb31d1dc))
* **cli:** fup ([094080d](https://github.com/folke/sidekick.nvim/commit/094080d5ca5b1dbe474cbdcefac63436881c8fe3))
* **cli:** prompt action ([8d9b06c](https://github.com/folke/sidekick.nvim/commit/8d9b06cabf5370f5e84798d86c84bc347cea859a))
* **cli:** removed some default keymaps since they clash with cli tools. Closes [#30](https://github.com/folke/sidekick.nvim/issues/30) ([8519d3b](https://github.com/folke/sidekick.nvim/commit/8519d3b777b39273e8734ab9e00f1c4e39805896))
* **cli:** set proper TERM for cli tools. Fixes [#37](https://github.com/folke/sidekick.nvim/issues/37) ([7608be2](https://github.com/folke/sidekick.nvim/commit/7608be2a532fe663e471bf23483e6537e73a0d51))
* **health:** special checks for LSP server bundled with copilot.lua and copilot.vim. Fixes [#15](https://github.com/folke/sidekick.nvim/issues/15) ([d11ee7f](https://github.com/folke/sidekick.nvim/commit/d11ee7f7209d3417d1bc007f387b665db43117bc))
* **mux:** `M:_sessions` -&gt; `M._sessions` ([c73cc39](https://github.com/folke/sidekick.nvim/commit/c73cc397cf4c01df774815d4f5e089390be3a59b))
* **mux:** better commands to get existing sessions ([feea2b2](https://github.com/folke/sidekick.nvim/commit/feea2b2560cd9229f72bef74e0d0e69754c34d5f))
* **nes:** allow any lsp server name containing `copilot` ([#9](https://github.com/folke/sidekick.nvim/issues/9)) ([74acbde](https://github.com/folke/sidekick.nvim/commit/74acbde14b824f67ba0194992bb669a053033711))
* **nes:** delete at end of file triggered error ([7b8769f](https://github.com/folke/sidekick.nvim/commit/7b8769f7f6c820b66965b91382fcf34d3da5889f))
* **opencode:** remove hack since it's no longer needed. See [#16](https://github.com/folke/sidekick.nvim/issues/16) ([f2dcd16](https://github.com/folke/sidekick.nvim/commit/f2dcd16641ebb7bedc86b3211d3f97c84954d4ae))
* **opencode:** work-around for opencode rendering artifacts by forcing `system` theme. See [#16](https://github.com/folke/sidekick.nvim/issues/16) ([d29fbc9](https://github.com/folke/sidekick.nvim/commit/d29fbc90a3593ffcd00244a8c48a6dd373013353))
* **terminal:** change initial delay from 2 seconds to 500 ms ([c7948f1](https://github.com/folke/sidekick.nvim/commit/c7948f12ae9c77433c95b701e46f05728e90cc44))
* **terminal:** check for exit code ~= 0 ([5bd2d01](https://github.com/folke/sidekick.nvim/commit/5bd2d0163b3bbe35c4f7b464cf9b070c33e1c59f))
* **terminal:** don't automatically close the terminal window when the command exited too quickly ([52a6ed4](https://github.com/folke/sidekick.nvim/commit/52a6ed40d312726a45ffc191fdc81791c4d928f5))
* **terminal:** don't close when cli tool exits too quickly ([63ec164](https://github.com/folke/sidekick.nvim/commit/63ec164ea9e88731b1fc69533eefe908731a625d))
* **terminal:** set winfixwidth and winfixheight when needed ([09dbae1](https://github.com/folke/sidekick.nvim/commit/09dbae13046193bf83d23e23297c678b62591424))
* **terminal:** startinsert on focus and stopinsert on blur ([5e9f9da](https://github.com/folke/sidekick.nvim/commit/5e9f9da7bd53d4777a3ee1ff94f8355473d1ab4b))
* **terminal:** use vim environ instead of uv ([0d99706](https://github.com/folke/sidekick.nvim/commit/0d997060670028544438fa3eb4d26c04492af1e7))
* **zellij:** disable session serialization for AI tools ([71d17b9](https://github.com/folke/sidekick.nvim/commit/71d17b92648b84fbe654fec07934fd5dbef330e4))

## [1.1.0](https://github.com/folke/sidekick.nvim/compare/v1.0.0...v1.1.0) (2025-09-29)


### Features

* **cli:** added ai tool urls ([51431b1](https://github.com/folke/sidekick.nvim/commit/51431b158c2cf76d65fcfd4166d29b7486b0999f))
* **cli:** added blur/is_focused ([614c08c](https://github.com/folke/sidekick.nvim/commit/614c08c00b71b56f2b2e99189ebf2a41e7127951))
* **cli:** added cli.blur to defocus the terminal window ([4e465c0](https://github.com/folke/sidekick.nvim/commit/4e465c0113166f43467c55ca1a5e42cd58b5eb45))
* **cli:** added custom snacks options for `vim.ui.select` ([8e8677c](https://github.com/folke/sidekick.nvim/commit/8e8677c2ea53feeb47f05bdcb3d02e1038a32dbb))
* **cli:** added support for starting AI cli tools in a zellij or tmux session ([0385dbf](https://github.com/folke/sidekick.nvim/commit/0385dbf7f597a27c14de99ee594670008fdf9b7a))
* **cli:** added toggle focus ([c83ebd5](https://github.com/folke/sidekick.nvim/commit/c83ebd52501a230276c9fa8b86657d044517a379))
* **cli:** added watcher to let Neovim know when an AI tool updated any buffers ([c1083fa](https://github.com/folke/sidekick.nvim/commit/c1083faba3e9f4b5cc53c610564c43bbb9bbfc4f))
* **cli:** AI cli tools integration ([ab5da08](https://github.com/folke/sidekick.nvim/commit/ab5da081ae5ba579c306f20de5e3598c7045151f))
* **cli:** cli tool keymaps ([ac353d4](https://github.com/folke/sidekick.nvim/commit/ac353d4be53a44cc05350c35f4d2bd41e116f328))
* **config:** `enabled` option that defaults to checking `vim.g|b.copilot.nes == false` ([9ab4458](https://github.com/folke/sidekick.nvim/commit/9ab44589492ae06639d1af2bf5be674a95e70460))
* **config:** added opencode and cursor to tools ([c11c1b9](https://github.com/folke/sidekick.nvim/commit/c11c1b98e364b4c28c8a940526b8118663555f05))
* **health:** add multiplexer checks ([a903fb1](https://github.com/folke/sidekick.nvim/commit/a903fb1ecaec153c3975a6de204c7f9da22e739e))
* **util:** debug logging ([6315c92](https://github.com/folke/sidekick.nvim/commit/6315c927a7c7913c8c9954c6d23b4e7830ddcc1e))
* **util:** debug notify ([9454ee7](https://github.com/folke/sidekick.nvim/commit/9454ee78ecbbaf416682ccf24830912cb7e3b153))
* **watch:** added config flag to enable/disable watch ([8a8c1ae](https://github.com/folke/sidekick.nvim/commit/8a8c1aeda4c98c434e109cd6a96b1aafd9957627))


### Bug Fixes

* **cli:** tag buffer for context ([08e67b8](https://github.com/folke/sidekick.nvim/commit/08e67b8d724a2a29bda89a6c3e97e8875c84a594))
* **cli:** toggle with focus by default ([c8e60d7](https://github.com/folke/sidekick.nvim/commit/c8e60d7802372f28761b5da189224ea20c4337ae))
* **context:** border cases ([ee09859](https://github.com/folke/sidekick.nvim/commit/ee09859a5e68bebfdfe890a15a889455070d2c54))
* **diff:** added support for Neovim &lt; 0.12 ([9166a6b](https://github.com/folke/sidekick.nvim/commit/9166a6b8bc2e3316cf404b76864d9cba84abb588))
* **diff:** better diff rendering to let extmarks behave ([90f693b](https://github.com/folke/sidekick.nvim/commit/90f693b161d0c0ba3aaa0d218661feb6a9f1e0c8))
* **diff:** fixed some edge cases for insertions before after first/last line of the buffer ([a3ec994](https://github.com/folke/sidekick.nvim/commit/a3ec994d53ed5d19321f198ad9604ce17bf97ae7))
* **diff:** hunk position for inline diff was sometimes wrong. Fixes [#4](https://github.com/folke/sidekick.nvim/issues/4) ([f421518](https://github.com/folke/sidekick.nvim/commit/f421518ebe9b0184d020d7694f2ffbcf40719aa3))
* **diff:** line insert before first line ([2cc5374](https://github.com/folke/sidekick.nvim/commit/2cc53741c5ec2eb8bd031495a45b635736edaabf))
* **nes:** only execute edit command when available ([49e79a6](https://github.com/folke/sidekick.nvim/commit/49e79a6d7a36e8d03ae790efe2c4b7a2c9b61376))
* **nes:** properly clear render flag and make it different from the disable flag ([3271eea](https://github.com/folke/sidekick.nvim/commit/3271eea2630e4342fa719e0b10ea75c7f99cdb55))
* **snacks:** load module instead of using global ([77bf35f](https://github.com/folke/sidekick.nvim/commit/77bf35f4ee4f41dbc40b739fa2d988e0fcf27bc9))
* **terminal:** open window before running cli tool. Fixes [#5](https://github.com/folke/sidekick.nvim/issues/5) ([4e4928c](https://github.com/folke/sidekick.nvim/commit/4e4928c7a271befe27e3b5a541951e93efd95eaa))
* **treesitter:** one-off with getting text before first highlight ([5e79172](https://github.com/folke/sidekick.nvim/commit/5e79172f947daf6e748e063f1283f795fafbdf23))
* **ui:** show only one sign ([f4545fa](https://github.com/folke/sidekick.nvim/commit/f4545faa29a02ddaf6ac8752b81d219ace7b4640))
* **watch:** disable debug ([cd69b41](https://github.com/folke/sidekick.nvim/commit/cd69b416dba425053545f5518610aa6d5e310de2))

## 1.0.0 (2025-09-27)


### Features

* added trigger/clear configs ([55beb96](https://github.com/folke/sidekick.nvim/commit/55beb9626bcbe7277d8aee15aca075e6befad138))
* **config:** configure copilot through Lsp events. Not needed to use `vim.lsp.config` for this ([3fe1f3d](https://github.com/folke/sidekick.nvim/commit/3fe1f3da260f870cd0e93b5ecc02a4140cdedc4d))
* **diff:** better inline diffing ([23ca2c6](https://github.com/folke/sidekick.nvim/commit/23ca2c6b89ccad93ed3a1aa9c1f559fcc8ed0df2))
* **diff:** diff config options ([ac5f9b8](https://github.com/folke/sidekick.nvim/commit/ac5f9b844fc998360fba7b8458517c8db8ca06aa))
* **diff:** diff options ([d606531](https://github.com/folke/sidekick.nvim/commit/d606531f617f1346551e1f840c6af03300d5cfb9))
* **diff:** diff refactoring ([ef2884e](https://github.com/folke/sidekick.nvim/commit/ef2884e513f45cca69e99fb3d39cca54e4bc8cae))
* **health:** added health check ([1f72350](https://github.com/folke/sidekick.nvim/commit/1f7235019511b04c4482d870966f2261955a1654))
* initial commit ([9464193](https://github.com/folke/sidekick.nvim/commit/94641937514c21c657128e76f474c03bd971ba58))
* **nes:** jump to end of text edit after apply ([77ab4b2](https://github.com/folke/sidekick.nvim/commit/77ab4b2815bb65e462155ba11c79e62477a1feee))
* **treesitter.slice:** allow to to be nil ([0bb097e](https://github.com/folke/sidekick.nvim/commit/0bb097ec52b88f2b67ea91ccef472709f72d8761))
* **treesitter:** update leading/trailing/eol whitespace hl_group ([6cf8067](https://github.com/folke/sidekick.nvim/commit/6cf8067fdb7aa4721d16fceade93936a37d42c37))
* **ui:** optional signs ([59abe52](https://github.com/folke/sidekick.nvim/commit/59abe526852fd3e56532452dfa49793b4d5e1b8b))
* **util:** split_words / split_chars ([5335ad9](https://github.com/folke/sidekick.nvim/commit/5335ad94baca9463dc02a6c767bda057dcf99992))


### Bug Fixes

* **config:** move result_type to diff ([489834c](https://github.com/folke/sidekick.nvim/commit/489834c0a7d58110b008043f2215369a66a90328))
* **diff:** diff fixes ([c816758](https://github.com/folke/sidekick.nvim/commit/c816758ae0f5698fc682c372313daa1cbefd2a2f))
* offset encoding ([11b38ae](https://github.com/folke/sidekick.nvim/commit/11b38ae68f0557c15e082d93c43e8eca40686fac))
* **status:** notify on copilot errors/warnings ([765c8e3](https://github.com/folke/sidekick.nvim/commit/765c8e3afe6b9c171403666171f03d983274df74))
* **ui:** one sign per hunk ([5a16ea8](https://github.com/folke/sidekick.nvim/commit/5a16ea84e983a4d5c6edaaa1a6662db2d138bf82))
