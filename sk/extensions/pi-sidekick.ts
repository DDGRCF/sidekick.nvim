import { appendFileSync, existsSync, mkdirSync, readFileSync, statSync, watchFile, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { homedir } from "node:os";

/**
 * Directory for standalone sideband event files. Mirrors
 * `vim.fn.stdpath("state") .. "/sidekick/events"` so `native_events` picks
 * these files up from its normal directory scan.
 */
function stateEventsDir(): string {
  const state = process.env.XDG_STATE_HOME;
  const base = state && state !== "" ? state : join(homedir(), ".local", "state");
  return join(base, "nvim", "sidekick", "events");
}

function eventsFilePath(): string | undefined {
  if (process.env.SIDEKICK_PI_EVENTS_FILE) {
    return process.env.SIDEKICK_PI_EVENTS_FILE;
  }
  const sessionFile = process.env.SIDEKICK_PI_SESSION_FILE;
  if (!sessionFile) return undefined;
  if (sessionFile.endsWith(".json")) {
    return sessionFile.slice(0, -".json".length) + ".events.jsonl";
  }
  return sessionFile + ".events.jsonl";
}

function siblingControlPath(suffix: string): string | undefined {
  const sessionFile = process.env.SIDEKICK_PI_SESSION_FILE;
  if (!sessionFile) return undefined;
  if (sessionFile.endsWith(".json")) {
    return sessionFile.slice(0, -".json".length) + suffix;
  }
  return sessionFile + suffix;
}

const PI_THINKING_LEVELS = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

function supportedThinkingLevels(model: any): string[] {
  if (!model?.reasoning) return ["off"];
  return PI_THINKING_LEVELS.filter((level) => {
    const mapped = model?.thinkingLevelMap?.[level];
    if (mapped === null) return false;
    if ((level === "xhigh" || level === "max") && mapped === undefined) return false;
    return true;
  });
}

function modelSlug(model: any): string {
  const id = String(model?.id || "");
  const provider = String(model?.provider || "");
  if (!id) return "";
  if (!provider || id.startsWith(`${provider}/`)) return id;
  return `${provider}/${id}`;
}

// Set on `session_start` when sidekick did not launch this process, so the
// installed global extension still reports lifecycle events for pi sessions
// started by hand. Module scoped because `appendEvent` resolves it.
let standaloneEventsPath: string | undefined;

function appendEvent(record: Record<string, unknown>): void {
  const path = eventsFilePath() ?? standaloneEventsPath;
  if (!path) return;
  try {
    mkdirSync(dirname(path), { recursive: true });
    appendFileSync(path, JSON.stringify({ ts: Date.now(), ...record }) + "\n", "utf8");
  } catch {
    // Best-effort sideband telemetry: never disrupt interactive Pi execution.
  }
}

export default function (pi: any) {
  let activeModel = "";
  let cmdOffset = 0;

  const resolveModel = (msg?: any, ctx?: any): string => {
    let m = msg?.model;
    if (m && typeof m === "object") m = modelSlug(m);
    if (typeof m === "string" && m) {
      if (!m.includes("/") && ctx?.model?.id === m) m = modelSlug(ctx.model);
      activeModel = m;
    } else if (ctx?.model) {
      activeModel = modelSlug(ctx.model);
    }
    return activeModel;
  };

  const writeStateSnapshot = (ctx?: any): void => {
    const statePath = siblingControlPath(".state.json");
    if (!statePath) return;
    try {
      mkdirSync(dirname(statePath), { recursive: true });
      const models = (ctx?.modelRegistry?.getAvailable?.() ?? []).map((m: any) => ({
        id: modelSlug(m),
        provider: String(m?.provider || ""),
        name: String(m?.name || m?.id || ""),
        reasoning: Boolean(m?.reasoning),
        thinkingLevels: supportedThinkingLevels(m),
      }));
      const currentThinking = typeof pi.getThinkingLevel === "function" ? pi.getThinkingLevel() : "";
      const activeCtxModel = ctx?.model;
      const fallbackLevels = ["off", "minimal", "low", "medium", "high"];
      const activeLevels = activeCtxModel ? supportedThinkingLevels(activeCtxModel) : [...fallbackLevels];
      const snap = {
        model: resolveModel(undefined, ctx),
        thinkingLevel: currentThinking,
        availableThinkingLevels: activeLevels,
        availableModels: models,
      };
      writeFileSync(statePath, JSON.stringify(snap), "utf8");
    } catch {
      // Best-effort snapshot sync.
    }
  };

  const processCmdFile = (ctx?: any): void => {
    const cmdPath = siblingControlPath(".cmd.jsonl");
    if (!cmdPath || !existsSync(cmdPath)) return;
    try {
      const sz = statSync(cmdPath).size;
      if (sz <= cmdOffset) return;
      const raw = readFileSync(cmdPath, "utf8");
      const delta = raw.slice(cmdOffset);
      cmdOffset = raw.length;
      for (const line of delta.split("\n")) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        try {
          const cmd = JSON.parse(trimmed);
          if (cmd.type === "set_thinking_level" && typeof cmd.level === "string" && typeof pi.setThinkingLevel === "function") {
            pi.setThinkingLevel(cmd.level);
          } else if (cmd.type === "set_model" && typeof cmd.model === "string" && typeof pi.setModel === "function") {
            const avail = ctx?.modelRegistry?.getAvailable?.() ?? [];
            const match = avail.find((m: any) => `${m.provider}/${m.id}` === cmd.model || m.id === cmd.model);
            if (match) {
              Promise.resolve(pi.setModel(match)).then(() => {
                if (typeof cmd.thinkingLevel === "string" && cmd.thinkingLevel && typeof pi.setThinkingLevel === "function") {
                  pi.setThinkingLevel(cmd.thinkingLevel);
                }
                writeStateSnapshot(ctx);
              }).catch(() => {});
            }
          }
        } catch {
          // Ignore malformed command line.
        }
      }
      writeStateSnapshot(ctx);
    } catch {
      // Ignore transient read errors.
    }
  };

  pi.on("session_start", (_event: any, ctx: any) => {
    const path = process.env.SIDEKICK_PI_SESSION_FILE;
    const id = ctx?.sessionManager?.getSessionId?.();
    const file = ctx?.sessionManager?.getSessionFile?.();
    if (path) {
      try {
        mkdirSync(dirname(path), { recursive: true });
        writeFileSync(path, JSON.stringify({ id, file }), "utf8");
      } catch {
        // Ignore write failures.
      }
      writeStateSnapshot(ctx);
      const cmdPath = siblingControlPath(".cmd.jsonl");
      if (cmdPath) {
        watchFile(cmdPath, { interval: 250 }, () => processCmdFile(ctx));
      }
    } else if (typeof id === "string" && id !== "") {
      // Sidekick did not launch this process (a hand-started `pi`). Still report
      // lifecycle events so activity detection never falls back to guessing
      // from footer text. The file name matches the `<tool>-<session_id>.jsonl`
      // convention that the Neovim watcher scans.
      const safe = id.replace(/[^a-zA-Z0-9_-]/g, "");
      standaloneEventsPath = safe === "" ? undefined : join(stateEventsDir(), `pi-${safe}.events.jsonl`);
    }
    appendEvent({ type: "session_start", id, file, model: resolveModel(undefined, ctx) });
  });

  pi.on("agent_start", (_event: any, ctx: any) => {
    appendEvent({ type: "agent_start", model: resolveModel(undefined, ctx) });
  });

  pi.on("message_start", (event: any, ctx: any) => {
    const role = event?.message?.role ?? "";
    const model = resolveModel(event?.message, ctx);
    appendEvent({ type: "message_start", role, model });
  });

  pi.on("message_update", (event: any, ctx: any) => {
    const ame = event?.assistantMessageEvent;
    if (!ame || typeof ame.type !== "string") return;
    const model = resolveModel(event?.message, ctx);
    switch (ame.type) {
      case "text_start":
        appendEvent({ type: "text_start", contentIndex: ame.contentIndex ?? 0, model });
        break;
      case "text_delta":
        if (typeof ame.delta === "string" && ame.delta.length > 0) {
          appendEvent({ type: "text_delta", contentIndex: ame.contentIndex ?? 0, delta: ame.delta, model });
        }
        break;
      case "text_end":
        appendEvent({ type: "text_end", contentIndex: ame.contentIndex ?? 0, content: ame.content ?? "", model });
        break;
      case "thinking_start":
        appendEvent({ type: "thinking_start", contentIndex: ame.contentIndex ?? 0, model });
        break;
      case "thinking_delta":
        if (typeof ame.delta === "string" && ame.delta.length > 0) {
          appendEvent({ type: "thinking_delta", contentIndex: ame.contentIndex ?? 0, delta: ame.delta, model });
        }
        break;
      case "thinking_end":
        appendEvent({ type: "thinking_end", contentIndex: ame.contentIndex ?? 0, content: ame.content ?? "", model });
        break;
      case "toolcall_start":
        appendEvent({ type: "toolcall_start", id: ame.id ?? "", toolName: ame.toolName ?? "", model });
        break;
      case "toolcall_end":
        appendEvent({
          type: "toolcall_end",
          id: ame.toolCall?.id ?? "",
          toolName: ame.toolCall?.name ?? "",
          model,
        });
        break;
    }
  });

  pi.on("tool_execution_start", (event: any) => {
    appendEvent({
      type: "tool_execution_start",
      toolCallId: event?.toolCallId ?? "",
      toolName: event?.toolName ?? "",
    });
  });

  pi.on("tool_execution_end", (event: any) => {
    appendEvent({
      type: "tool_execution_end",
      toolCallId: event?.toolCallId ?? "",
      toolName: event?.toolName ?? "",
      isError: Boolean(event?.isError),
    });
  });

  pi.on("message_end", (event: any, ctx: any) => {
    const role = event?.message?.role ?? "";
    const model = resolveModel(event?.message, ctx);
    appendEvent({ type: "message_end", role, model });
  });

  pi.on("ui_prompt_start", (event: any) => {
    appendEvent({ type: "ui_prompt_start", kind: event?.kind ?? "" });
  });

  pi.on("ui_prompt_end", (event: any) => {
    appendEvent({ type: "ui_prompt_end", kind: event?.kind ?? "" });
  });

  pi.on("agent_end", (_event: any, ctx: any) => {
    appendEvent({ type: "agent_end", model: resolveModel(undefined, ctx) });
  });

  pi.on("agent_settled", (event: any, ctx: any) => {
    appendEvent({
      type: "agent_settled",
      aborted: Boolean(event?.aborted),
      model: resolveModel(undefined, ctx),
    });
  });
}
