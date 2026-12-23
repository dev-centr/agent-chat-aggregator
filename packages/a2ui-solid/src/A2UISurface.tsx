import type { JSX } from "@solidjs/web";
import { createMemo, createSignal, Show } from "solid-js";

import { processA2UIMessages, setByPointer } from "./processor.ts";
import type { A2UIActionEvent, A2UIMessage, A2UISurfaceState } from "./types.ts";
import { renderBasicComponent, type CatalogRenderContext } from "./components/BasicCatalog.tsx";
import { renderChangelogComponent } from "./components/ChangelogCatalog.tsx";

export interface A2UISurfaceProps {
  messages: readonly A2UIMessage[];
  surfaceId?: string;
  onAction?: (event: A2UIActionEvent) => void;
  class?: string;
}

export function A2UISurface(props: A2UISurfaceProps): JSX.Element {
  const [dataOverrides, setDataOverrides] = createSignal<Record<string, Record<string, unknown>>>({});

  const surface = createMemo<A2UISurfaceState | null>(() => {
    const map = processA2UIMessages(props.messages);
    const key = props.surfaceId ?? Object.keys(map)[0];
    if (!key || !map[key]) return null;
    const base = map[key];
    const override = dataOverrides()[key];
    return override ? { ...base, dataModel: { ...base.dataModel, ...override } } : base;
  });

  const renderNode = (s: A2UISurfaceState, id: string, seen: Set<string>): JSX.Element => {
    if (seen.has(id)) {
      return (
        <div class="rounded bg-[hsl(var(--status-error)/0.1)] px-2 py-1 font-mono text-[11px] text-[hsl(var(--status-error))]">
          Cycle detected at component "{id}"
        </div>
      );
    }
    const def = s.components[id];
    if (!def) return null;
    const nextSeen = new Set(seen);
    nextSeen.add(id);

    const ctx: CatalogRenderContext = {
      surfaceId: s.surfaceId,
      dataModel: s.dataModel,
      renderChild: (cid: string) => renderNode(s, cid, nextSeen),
      onAction: props.onAction,
      onDataChange: (path: string, value: unknown) => {
        setDataOverrides((prev) => ({
          ...prev,
          [s.surfaceId]: setByPointer(prev[s.surfaceId] ?? s.dataModel, path, value, "replace"),
        }));
      },
    };

    const custom = renderChangelogComponent(def, ctx, (nestedMsgs) => (
      <A2UISurface messages={nestedMsgs} onAction={props.onAction} />
    ));
    if (custom !== null) return custom;

    const basic = renderBasicComponent(def, ctx);
    if (basic !== null) return basic;

    return (
      <div class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-2))] p-2.5 font-mono text-[11px] text-[hsl(var(--text-muted))]">
        Unknown A2UI component: <strong class="text-[hsl(var(--text-primary))]">{def.component}</strong>
      </div>
    );
  };

  return (
    <Show
      when={surface()}
      fallback={
        <div class="rounded-lg bg-[hsl(var(--surface-1))] p-6 text-center text-xs text-[hsl(var(--text-muted))] ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
          No A2UI surface loaded.
        </div>
      }
    >
      {(s) => <div class={props.class ?? "flex flex-col gap-4"}>{renderNode(s(), s().rootId, new Set())}</div>}
    </Show>
  );
}
