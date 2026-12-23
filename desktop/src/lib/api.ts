import type { A2UIMessage } from "@a2ui/solid";

export type Lens = "topic" | "harness" | "machine";

export interface StoreConfig {
  id: string;
  label: string;
  level: "personal" | "org" | "team" | "domain";
  backend: "local" | "folder" | "gdrive" | "http";
  subscribed: boolean;
  path?: string;
  url?: string;
  folderId?: string;
  tokenEnv?: string;
  tokenFile?: string;
}

export interface TreeNode {
  path: string;
  label: string;
  status: "emerging" | "concreted";
  pinned: boolean;
  count: number;
  unviewed: number;
  children: TreeNode[];
}

export interface SurfaceResponse {
  surfaceId: string;
  catalogId: string;
  messages: A2UIMessage[];
  entry?: Record<string, unknown>;
}

export interface StatusResponse {
  ok: boolean;
  version: string;
  dbPath: string;
  storesConfigPath: string;
  machine: string;
  stores: StoreConfig[];
  analytics: {
    totalEntries: number;
    unviewedEntries: number;
    totalMemberships: number;
    dedupSaved: number;
    totalCommits: number;
    unviewedCommits: number;
    activeTopics: number;
    concretedTopics: number;
  };
}

export function isTauri(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export async function apiRequest<T>(
  method: "GET" | "POST",
  path: string,
  body?: unknown,
): Promise<T> {
  if (isTauri()) {
    const { invoke } = await import("@tauri-apps/api/core");
    return invoke<T>("api", { method, path, body: body ?? null });
  }
  const res = await fetch(path, {
    method,
    headers: {
      "Content-Type": "application/json",
      "X-ACA-Client": "agent-chat-aggregator-web",
    },
    body: method === "POST" ? JSON.stringify(body ?? {}) : undefined,
  });
  const data = await res.json();
  if (!res.ok) {
    throw new Error(data?.error?.message ?? `HTTP ${res.status}`);
  }
  return data as T;
}

export async function openExternalUrl(url: string): Promise<void> {
  if (isTauri()) {
    const { invoke } = await import("@tauri-apps/api/core");
    await invoke("open_url", { url });
    return;
  }
  window.open(url, "_blank", "noopener,noreferrer");
}

export async function subscribeEvents(onEvent: (kind: string, detail: string) => void): Promise<() => void> {
  if (isTauri()) {
    const { listen } = await import("@tauri-apps/api/event");
    const unlisten = await listen<{ type?: string; detail?: string }>("aca://event", (ev) => {
      onEvent(ev.payload?.type ?? "update", ev.payload?.detail ?? "");
    });
    return unlisten;
  }
  const es = new EventSource("/v1/events");
  es.addEventListener("aca", (ev) => {
    try {
      const data = JSON.parse((ev as MessageEvent).data) as { type?: string; detail?: string };
      onEvent(data.type ?? "update", data.detail ?? "");
    } catch {
      onEvent("update", "");
    }
  });
  return () => es.close();
}

export function buildQuery(params: Record<string, string | number | boolean | undefined>): string {
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined || v === "") continue;
    sp.set(k, String(v));
  }
  const qs = sp.toString();
  return qs ? `?${qs}` : "";
}
