import type {
  A2UIComponentDef,
  A2UIMessage,
  A2UISurfaceState,
  VegaBarPoint,
} from "./types.ts";

export const DEFAULT_CATALOG_ID = "https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json";

/** Unescape one RFC-6901 JSON Pointer segment. */
function decodeSegment(seg: string): string {
  return seg.replaceAll("~1", "/").replaceAll("~0", "~");
}

/** Parse an RFC-6901 JSON Pointer path into segments. */
export function parseJsonPointer(pointer: string): string[] {
  if (!pointer || pointer === "/") return [];
  const trimmed = pointer.startsWith("/") ? pointer.slice(1) : pointer;
  return trimmed.split("/").map(decodeSegment);
}

/** Read a value at an RFC-6901 JSON Pointer path inside a data model. */
export function getByPointer(root: unknown, pointer: string): unknown {
  const segments = parseJsonPointer(pointer);
  let current: unknown = root;
  for (const seg of segments) {
    if (current === null || current === undefined) return undefined;
    if (Array.isArray(current)) {
      const idx = Number(seg);
      if (!Number.isInteger(idx) || idx < 0 || idx >= current.length) return undefined;
      current = current[idx];
    } else if (typeof current === "object") {
      current = (current as Record<string, unknown>)[seg];
    } else {
      return undefined;
    }
  }
  return current;
}

/** Immutably set or delete a value at an RFC-6901 JSON Pointer path. */
export function setByPointer(
  root: Record<string, unknown>,
  pointer: string,
  value: unknown,
  op: "add" | "replace" | "remove" = "replace",
): Record<string, unknown> {
  const segments = parseJsonPointer(pointer);
  if (segments.length === 0) {
    if (op === "remove") return {};
    if (value && typeof value === "object" && !Array.isArray(value)) {
      return { ...(value as Record<string, unknown>) };
    }
    return { ...root };
  }

  const clone: Record<string, unknown> = structuredClone(root);
  let cursor: Record<string, unknown> | unknown[] = clone;
  for (let i = 0; i < segments.length - 1; i++) {
    const seg = segments[i];
    if (Array.isArray(cursor)) {
      const idx = Number(seg);
      if (cursor[idx] === undefined || typeof cursor[idx] !== "object" || cursor[idx] === null) {
        cursor[idx] = {};
      }
      cursor = cursor[idx] as Record<string, unknown> | unknown[];
    } else {
      const next = cursor[seg];
      if (next === undefined || typeof next !== "object" || next === null) {
        cursor[seg] = {};
      }
      cursor = cursor[seg] as Record<string, unknown> | unknown[];
    }
  }

  const last = segments[segments.length - 1];
  if (Array.isArray(cursor)) {
    const idx = Number(last);
    if (op === "remove") {
      if (Number.isInteger(idx) && idx >= 0 && idx < cursor.length) cursor.splice(idx, 1);
    } else if (Number.isInteger(idx) && idx >= 0) {
      cursor[idx] = value;
    }
  } else if (op === "remove") {
    delete cursor[last];
  } else {
    cursor[last] = value;
  }
  return clone;
}

/** Detect `{ path: "/..." }` dynamic pointer binding objects. */
export function isPointerRef(value: unknown): value is { path: string } {
  return (
    value !== null &&
    typeof value === "object" &&
    !Array.isArray(value) &&
    typeof (value as { path?: unknown }).path === "string" &&
    Object.keys(value).length === 1
  );
}

/** Resolve a literal value or RFC-6901 pointer ref against a surface data model. */
export function resolveDynamic<T = unknown>(
  value: unknown,
  dataModel: Record<string, unknown>,
  fallback?: T,
): T {
  if (isPointerRef(value)) {
    const resolved = getByPointer(dataModel, value.path);
    return (resolved === undefined ? fallback : resolved) as T;
  }
  return (value === undefined ? fallback : value) as T;
}

/** Resolve all top-level pointer refs in an action context object. */
export function resolveContext(
  context: Record<string, unknown> | undefined,
  dataModel: Record<string, unknown>,
): Record<string, unknown> {
  if (!context) return {};
  const out: Record<string, unknown> = {};
  for (const [key, val] of Object.entries(context)) {
    out[key] = resolveDynamic(val, dataModel);
  }
  return out;
}

/** Apply a single A2UI v1.0 message to a map of active surfaces. */
export function applyA2UIMessage(
  surfaces: Record<string, A2UISurfaceState>,
  message: A2UIMessage,
): Record<string, A2UISurfaceState> {
  if ("createSurface" in message && message.createSurface) {
    const p = message.createSurface;
    const components: Record<string, A2UIComponentDef> = {};
    for (const c of p.components ?? []) {
      if (c && typeof c.id === "string") components[c.id] = c;
    }
    const rootId = components.root ? "root" : (p.components?.[0]?.id ?? "root");
    return {
      ...surfaces,
      [p.surfaceId]: {
        surfaceId: p.surfaceId,
        catalogId: p.catalogId ?? DEFAULT_CATALOG_ID,
        rootId,
        components,
        dataModel: p.dataModel ? structuredClone(p.dataModel) : {},
        metadata: p.metadata ? { ...p.metadata } : {},
      },
    };
  }

  if ("updateComponents" in message && message.updateComponents) {
    const p = message.updateComponents;
    const existing = surfaces[p.surfaceId];
    if (!existing) return surfaces;
    const nextComponents = { ...existing.components };
    for (const c of p.components ?? []) {
      if (c && typeof c.id === "string") nextComponents[c.id] = c;
    }
    return {
      ...surfaces,
      [p.surfaceId]: {
        ...existing,
        rootId: nextComponents.root ? "root" : existing.rootId,
        components: nextComponents,
      },
    };
  }

  if ("updateDataModel" in message && message.updateDataModel) {
    const p = message.updateDataModel;
    const existing = surfaces[p.surfaceId];
    if (!existing) return surfaces;
    const nextData = setByPointer(existing.dataModel, p.path ?? "/", p.value, p.op ?? "replace");
    return {
      ...surfaces,
      [p.surfaceId]: {
        ...existing,
        dataModel: nextData,
      },
    };
  }

  if ("deleteSurface" in message && message.deleteSurface) {
    const next = { ...surfaces };
    delete next[message.deleteSurface.surfaceId];
    return next;
  }

  return surfaces;
}

/** Apply an ordered list of A2UI v1.0 messages and return the resulting surface map. */
export function processA2UIMessages(messages: readonly A2UIMessage[]): Record<string, A2UISurfaceState> {
  let state: Record<string, A2UISurfaceState> = {};
  for (const msg of messages) {
    state = applyA2UIMessage(state, msg);
  }
  return state;
}

/** Extract the first or named surface state from a message list. */
export function surfaceFromMessages(
  messages: readonly A2UIMessage[],
  surfaceId?: string,
): A2UISurfaceState | null {
  const map = processA2UIMessages(messages);
  if (surfaceId) return map[surfaceId] ?? null;
  const firstKey = Object.keys(map)[0];
  return firstKey ? map[firstKey] : null;
}

/** Extract normalized chart points from a basic Vega-Lite inline data spec. */
export function extractVegaBarPoints(spec: unknown): VegaBarPoint[] {
  if (!spec || typeof spec !== "object") return [];
  const rec = spec as {
    data?: { values?: Array<Record<string, unknown>> };
    encoding?: {
      x?: { field?: string };
      y?: { field?: string };
      color?: { field?: string };
    };
  };
  const values = rec.data?.values;
  if (!Array.isArray(values)) return [];
  const xField = rec.encoding?.x?.field ?? "label";
  const yField = rec.encoding?.y?.field ?? "value";
  const colorField = rec.encoding?.color?.field;
  const points: VegaBarPoint[] = [];
  for (const row of values) {
    const label = String(row[xField] ?? "");
    const rawVal = Number(row[yField] ?? 0);
    points.push({
      label,
      value: Number.isFinite(rawVal) ? rawVal : 0,
      series: colorField ? String(row[colorField] ?? "") : undefined,
    });
  }
  return points;
}

/** Validate that a component ID traversal does not hit a cycle. */
export function collectReachableIds(
  components: Record<string, A2UIComponentDef>,
  rootId: string,
): { order: string[]; cycles: string[] } {
  const order: string[] = [];
  const cycles: string[] = [];
  const visiting = new Set<string>();
  const visited = new Set<string>();

  function visit(id: string): void {
    if (visiting.has(id)) {
      cycles.push(id);
      return;
    }
    if (visited.has(id)) return;
    const def = components[id];
    if (!def) return;
    visiting.add(id);
    order.push(id);
    if (typeof def.child === "string") visit(def.child);
    if (Array.isArray(def.children)) {
      for (const cid of def.children) {
        if (typeof cid === "string") visit(cid);
      }
    }
    visiting.delete(id);
    visited.add(id);
  }

  visit(rootId);
  return { order, cycles };
}
