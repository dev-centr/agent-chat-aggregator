import type { Lens } from "./api";

interface ModelContextTool {
  name: string;
  description: string;
  inputSchema?: Record<string, unknown>;
  execute: (args: Record<string, unknown>) => Promise<unknown> | unknown;
}

interface ModelContext {
  registerTool: (tool: ModelContextTool) => void;
}

declare global {
  interface Document {
    modelContext?: ModelContext;
  }
}

export interface WebMCPHandlers {
  setLens: (lens: Lens) => void;
  openHome: () => void;
  openTopic: (topicPath: string) => void;
  syncAll: () => Promise<unknown>;
  markEntryViewed: (entryHash: string, viewed: boolean) => Promise<unknown>;
  markTopicViewed: (topicPath: string) => Promise<unknown>;
  removeStore: (storeId: string) => Promise<unknown>;
}

/**
 * Mandatory Web Band A baseline: feature-detect `document.modelContext` and
 * register domain tools with explicit confirmation gates on destructive actions.
 */
export function registerWebMCPTools(handlers: WebMCPHandlers): void {
  const mc = typeof document !== "undefined" ? document.modelContext : undefined;
  if (!mc || typeof mc.registerTool !== "function") return;

  mc.registerTool({
    name: "get_site_entrypoints",
    description: "List primary navigation views and supported hierarchy lenses in Agent Chat Aggregator.",
    execute: () => ({
      routes: ["home", "topic", "entry", "settings", "stores"],
      lenses: ["topic", "harness", "machine"],
      defaultLens: "topic",
    }),
  });

  mc.registerTool({
    name: "switch_lens",
    description: "Switch the hierarchy lens between topic, harness, and machine without modifying stored data.",
    inputSchema: {
      type: "object",
      properties: { lens: { type: "string", enum: ["topic", "harness", "machine"] } },
      required: ["lens"],
    },
    execute: (args) => {
      const lens = String(args.lens ?? "topic") as Lens;
      handlers.setLens(lens);
      return { ok: true, lens };
    },
  });

  mc.registerTool({
    name: "open_topic",
    description: "Navigate to a specific topic path timeline.",
    inputSchema: {
      type: "object",
      properties: { topicPath: { type: "string" } },
      required: ["topicPath"],
    },
    execute: (args) => {
      const tp = String(args.topicPath ?? "");
      handlers.openTopic(tp);
      return { ok: true, topicPath: tp };
    },
  });

  mc.registerTool({
    name: "sync_stores",
    description: "Synchronize subscribed personal, org, team, and cloud stores.",
    execute: () => handlers.syncAll(),
  });

  mc.registerTool({
    name: "mark_entry_viewed",
    description: "Mark or unmark a deduplicated entry hash as viewed across all subscribed stores.",
    inputSchema: {
      type: "object",
      properties: { entryHash: { type: "string" }, viewed: { type: "boolean" } },
      required: ["entryHash"],
    },
    execute: (args) => handlers.markEntryViewed(String(args.entryHash), args.viewed !== false),
  });

  mc.registerTool({
    name: "mark_all_viewed",
    description: "Mark every entry in a topic as viewed (confirmation gated).",
    inputSchema: {
      type: "object",
      properties: { topicPath: { type: "string" }, confirmed: { type: "boolean" } },
      required: ["topicPath"],
    },
    execute: (args) => {
      if (!args.confirmed && !window.confirm(`Mark all entries in "${args.topicPath}" as viewed?`)) {
        return { ok: false, cancelled: true };
      }
      return handlers.markTopicViewed(String(args.topicPath));
    },
  });

  mc.registerTool({
    name: "remove_store",
    description: "Remove a subscribed store from stores.kdl (confirmation gated).",
    inputSchema: {
      type: "object",
      properties: { storeId: { type: "string" }, confirmed: { type: "boolean" } },
      required: ["storeId"],
    },
    execute: (args) => {
      if (!args.confirmed && !window.confirm(`Remove store "${args.storeId}" from subscriptions?`)) {
        return { ok: false, cancelled: true };
      }
      return handlers.removeStore(String(args.storeId));
    },
  });
}
