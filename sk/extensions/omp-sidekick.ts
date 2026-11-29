import { appendFileSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

function controlPath(pi: any): string | undefined {
  return pi.getFlag("sidekick-session-file") || process.env.SIDEKICK_OMP_SESSION_FILE;
}

function eventsFilePath(pi: any): string | undefined {
  const path = controlPath(pi);
  if (!path) return undefined;
  return path.endsWith(".json") ? path.slice(0, -".json".length) + ".events.jsonl" : path + ".events.jsonl";
}

function appendEvent(pi: any, record: Record<string, unknown>): void {
  const path = eventsFilePath(pi);
  if (!path) return;
  try {
    mkdirSync(dirname(path), { recursive: true });
    appendFileSync(path, JSON.stringify({ ts: Date.now(), ...record }) + "\n", "utf8");
  } catch {
    // Best-effort sideband telemetry: never disrupt interactive OMP execution.
  }
}

export default function (pi: any) {
  pi.registerFlag("sidekick-session-file", {
    description: "Internal Sidekick session tracking file",
    type: "string",
  });

  const persist = (_event: any, ctx: any) => {
    const path = controlPath(pi);
    if (!path) return;
    const id = ctx.sessionManager.getSessionId();
    const file = ctx.sessionManager.getSessionFile();
    writeFileSync(path, JSON.stringify({ id, file }), "utf8");
    appendEvent(pi, { type: "session_start", id, file });
  };

  pi.on("session_start", persist);
  pi.on("session_switch", persist);
  pi.on("agent_start", () => appendEvent(pi, { type: "agent_start" }));
  pi.on("tool_execution_start", (event: any) =>
    appendEvent(pi, { type: "tool_execution_start", toolCallId: event?.toolCallId ?? "", toolName: event?.toolName ?? "" }),
  );
  pi.on("tool_execution_end", (event: any) =>
    appendEvent(pi, { type: "tool_execution_end", toolCallId: event?.toolCallId ?? "", toolName: event?.toolName ?? "" }),
  );
  pi.on("ui_prompt_start", (event: any) => appendEvent(pi, { type: "ui_prompt_start", kind: event?.kind ?? "" }));
  pi.on("ui_prompt_end", (event: any) => appendEvent(pi, { type: "ui_prompt_end", kind: event?.kind ?? "" }));
  pi.on("agent_end", () => appendEvent(pi, { type: "agent_end" }));
  pi.on("agent_settled", (event: any) => appendEvent(pi, { type: "agent_settled", aborted: Boolean(event?.aborted) }));
}
