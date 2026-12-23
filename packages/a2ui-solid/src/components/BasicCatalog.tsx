import type { JSX } from "@solidjs/web";
import { createSignal, For, Show } from "solid-js";

import { resolveContext, resolveDynamic } from "../processor.ts";
import type { A2UIAction, A2UIActionEvent, A2UIComponentDef } from "../types.ts";

export interface CatalogRenderContext {
  surfaceId: string;
  dataModel: Record<string, unknown>;
  renderChild: (id: string) => JSX.Element;
  onAction?: (event: A2UIActionEvent) => void;
  onDataChange?: (path: string, value: unknown) => void;
}

function fireAction(ctx: CatalogRenderContext, def: A2UIComponentDef, rawAction: unknown): void {
  if (!ctx.onAction || !rawAction || typeof rawAction !== "object") return;
  const action = rawAction as A2UIAction;
  if (typeof action.name !== "string") return;
  ctx.onAction({
    surfaceId: ctx.surfaceId,
    componentId: def.id,
    action,
    payload: resolveContext(action.context, ctx.dataModel),
  });
}

function pointerPath(value: unknown): string | null {
  if (value && typeof value === "object" && "path" in value && typeof (value as { path?: unknown }).path === "string") {
    return (value as { path: string }).path;
  }
  return null;
}

function textClass(variant: string): string {
  switch (variant) {
    case "h1":
      return "text-2xl font-semibold tracking-tight text-[hsl(var(--text-primary))]";
    case "h2":
      return "text-xl font-semibold tracking-tight text-[hsl(var(--text-primary))]";
    case "h3":
      return "text-base font-semibold text-[hsl(var(--text-primary))]";
    case "h4":
      return "text-sm font-semibold text-[hsl(var(--text-primary))]";
    case "caption":
      return "text-xs text-[hsl(var(--text-muted))]";
    default:
      return "text-sm leading-relaxed text-[hsl(var(--text-primary))]";
  }
}

export function renderBasicComponent(def: A2UIComponentDef, ctx: CatalogRenderContext): JSX.Element | null {
  const { dataModel } = ctx;

  switch (def.component) {
    case "Text": {
      const text = String(resolveDynamic(def.text ?? def.value, dataModel, ""));
      const variant = String(def.variant ?? def.usageHint ?? "body");
      return <p class={textClass(variant)}>{text}</p>;
    }

    case "Image": {
      const url = String(resolveDynamic(def.url ?? def.src, dataModel, ""));
      const alt = String(resolveDynamic(def.alt ?? "", dataModel, ""));
      return (
        <Show when={url}>
          <img
            src={url}
            alt={alt}
            class="max-h-96 max-w-full rounded-md border border-[hsl(var(--border-subtle))] object-contain"
          />
        </Show>
      );
    }

    case "Icon": {
      const name = String(resolveDynamic(def.name, dataModel, ""));
      return (
        <span
          class="inline-flex h-6 w-6 items-center justify-center rounded-sm bg-[hsl(var(--surface-2))] font-mono text-[11px] text-[hsl(var(--text-muted))]"
          title={name}
        >
          {name.slice(0, 2).toUpperCase()}
        </span>
      );
    }

    case "Video": {
      const url = String(resolveDynamic(def.url, dataModel, ""));
      return (
        <Show when={url}>
          <video controls src={url} class="max-h-80 w-full rounded-md border border-[hsl(var(--border-subtle))]" />
        </Show>
      );
    }

    case "AudioPlayer": {
      const url = String(resolveDynamic(def.url, dataModel, ""));
      return (
        <Show when={url}>
          <audio controls src={url} class="w-full" />
        </Show>
      );
    }

    case "Row": {
      const kids = Array.isArray(def.children) ? def.children : [];
      const wrap = def.wrap === false ? "flex-nowrap" : "flex-wrap";
      const gap = typeof def.gap === "number" ? `${def.gap}px` : "0.75rem";
      return (
        <div
          class={`flex flex-row items-stretch ${wrap}`}
          style={{ gap, "align-items": String(def.alignment ?? "stretch") }}
        >
          <For each={kids}>
            {(cid) => (
              <div class="min-w-0 flex-1" style={def.distribution === "packed" ? { flex: "0 1 auto" } : undefined}>
                {ctx.renderChild(cid)}
              </div>
            )}
          </For>
        </div>
      );
    }

    case "Column": {
      const kids = Array.isArray(def.children) ? def.children : [];
      const gap = typeof def.gap === "number" ? `${def.gap}px` : "0.75rem";
      return (
        <div class="flex min-w-0 flex-col" style={{ gap }}>
          <For each={kids}>{(cid) => ctx.renderChild(cid)}</For>
        </div>
      );
    }

    case "List": {
      const kids = Array.isArray(def.children) ? def.children : [];
      const isRow = def.direction === "horizontal";
      return (
        <div class={isRow ? "flex flex-row gap-3 overflow-x-auto pb-1" : "flex flex-col gap-3"}>
          <For each={kids}>{(cid) => ctx.renderChild(cid)}</For>
        </div>
      );
    }

    case "Card": {
      const title = def.title ? String(resolveDynamic(def.title, dataModel, "")) : "";
      const kids = Array.isArray(def.children) ? def.children : def.child ? [def.child] : [];
      return (
        <section class="rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
          <Show when={title}>
            <h3 class="mb-2 text-sm font-semibold text-[hsl(var(--text-primary))]">{title}</h3>
          </Show>
          <div class="flex flex-col gap-2.5">
            <For each={kids}>{(cid) => ctx.renderChild(cid)}</For>
          </div>
        </section>
      );
    }

    case "Tabs": {
      const tabs = Array.isArray(def.tabItems ?? def.tabs)
        ? ((def.tabItems ?? def.tabs) as Array<{ title?: string; label?: string; child?: string }>)
        : [];
      const [activeIdx, setActiveIdx] = createSignal(0);
      return (
        <div class="flex flex-col gap-3">
          <div class="flex flex-wrap gap-1 border-b border-[hsl(var(--border-subtle))] pb-2">
            <For each={tabs}>
              {(tab, i) => (
                <button
                  type="button"
                  onClick={() => setActiveIdx(i())}
                  class={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors ${
                    activeIdx() === i()
                      ? "bg-[hsl(var(--surface-3))] text-[hsl(var(--text-primary))]"
                      : "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                  }`}
                >
                  {String(resolveDynamic(tab.title ?? tab.label ?? `Tab ${i() + 1}`, dataModel, ""))}
                </button>
              )}
            </For>
          </div>
          <Show when={tabs[activeIdx()]?.child}>
            {(cid) => <div>{ctx.renderChild(cid())}</div>}
          </Show>
        </div>
      );
    }

    case "Modal": {
      const [open, setOpen] = createSignal(false);
      const triggerId = typeof def.entryPointChild === "string" ? def.entryPointChild : typeof def.trigger === "string" ? def.trigger : "";
      const contentId = typeof def.contentChild === "string" ? def.contentChild : typeof def.child === "string" ? def.child : "";
      return (
        <div>
          <Show when={triggerId}>
            <div onClick={() => setOpen(true)} class="inline-block cursor-pointer">
              {ctx.renderChild(triggerId)}
            </div>
          </Show>
          <Show when={open()}>
            <div
              class="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4"
              onClick={(e) => {
                if (e.target === e.currentTarget) setOpen(false);
              }}
            >
              <div class="max-h-[85vh] w-full max-w-2xl overflow-auto rounded-lg border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] p-5">
                <div class="mb-3 flex justify-end">
                  <button
                    type="button"
                    onClick={() => setOpen(false)}
                    class="rounded-md px-2 py-1 text-xs text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                  >
                    Close
                  </button>
                </div>
                <Show when={contentId}>{ctx.renderChild(contentId)}</Show>
              </div>
            </div>
          </Show>
        </div>
      );
    }

    case "Divider":
      return <hr class="my-1 border-0 border-t border-[hsl(var(--border-subtle))]" />;

    case "Button": {
      const label = def.label !== undefined ? String(resolveDynamic(def.label, dataModel, "")) : "";
      const isPrimary = def.variant === "primary" || def.primary === true;
      return (
        <button
          type="button"
          onClick={() => fireAction(ctx, def, def.action)}
          class={`inline-flex min-h-[32px] items-center justify-center gap-1.5 rounded-md px-3 py-1.5 text-xs font-medium transition-colors ${
            isPrimary
              ? "bg-[hsl(var(--copper))] text-[hsl(var(--copper-ink))] hover:opacity-90"
              : "border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-2))] text-[hsl(var(--text-primary))] hover:bg-[hsl(var(--surface-3))]"
          }`}
        >
          <Show when={def.child} fallback={label}>
            {ctx.renderChild(String(def.child))}
          </Show>
        </button>
      );
    }

    case "TextField": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const value = String(resolveDynamic(def.value ?? def.text, dataModel, ""));
      const path = pointerPath(def.value ?? def.text);
      const isLong = def.variant === "longText" || def.textFieldType === "longText";
      return (
        <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
          <Show when={label}>
            <span>{label}</span>
          </Show>
          <Show
            when={isLong}
            fallback={
              <input
                type={def.variant === "obscured" ? "password" : def.variant === "number" ? "number" : "text"}
                value={value}
                onInput={(e) => path && ctx.onDataChange?.(path, e.currentTarget.value)}
                class="min-h-[34px] rounded-md border border-[hsl(var(--border-strong))] bg-[hsl(var(--surface-1))] px-2.5 text-sm text-[hsl(var(--text-primary))]"
              />
            }
          >
            <textarea
              value={value}
              rows={3}
              onInput={(e) => path && ctx.onDataChange?.(path, e.currentTarget.value)}
              class="rounded-md border border-[hsl(var(--border-strong))] bg-[hsl(var(--surface-1))] px-2.5 py-1.5 text-sm text-[hsl(var(--text-primary))]"
            />
          </Show>
        </label>
      );
    }

    case "CheckBox": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const checked = Boolean(resolveDynamic(def.value, dataModel, false));
      const path = pointerPath(def.value);
      return (
        <label class="inline-flex min-h-[28px] cursor-pointer items-center gap-2 text-sm text-[hsl(var(--text-primary))]">
          <input
            type="checkbox"
            checked={checked}
            onChange={(e) => path && ctx.onDataChange?.(path, e.currentTarget.checked)}
            class="h-4 w-4 accent-[hsl(var(--copper))]"
          />
          <span>{label}</span>
        </label>
      );
    }

    case "ChoicePicker": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const options = Array.isArray(def.options)
        ? (def.options as Array<{ label?: string; value?: string }>)
        : [];
      const current = String(resolveDynamic(def.value, dataModel, ""));
      const path = pointerPath(def.value);
      return (
        <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
          <Show when={label}>
            <span>{label}</span>
          </Show>
          <select
            value={current}
            onChange={(e) => path && ctx.onDataChange?.(path, e.currentTarget.value)}
            class="min-h-[34px] rounded-md border border-[hsl(var(--border-strong))] bg-[hsl(var(--surface-1))] px-2.5 text-sm text-[hsl(var(--text-primary))]"
          >
            <For each={options}>
              {(opt) => <option value={String(opt.value ?? "")}>{String(opt.label ?? opt.value ?? "")}</option>}
            </For>
          </select>
        </label>
      );
    }

    case "Slider": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const value = Number(resolveDynamic(def.value, dataModel, 0));
      const min = Number(def.min ?? 0);
      const max = Number(def.max ?? 100);
      const path = pointerPath(def.value);
      return (
        <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
          <div class="flex justify-between">
            <span>{label}</span>
            <span class="font-mono">{value}</span>
          </div>
          <input
            type="range"
            min={min}
            max={max}
            value={value}
            onInput={(e) => path && ctx.onDataChange?.(path, Number(e.currentTarget.value))}
            class="w-full accent-[hsl(var(--copper))]"
          />
        </label>
      );
    }

    case "DateTimeInput": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const value = String(resolveDynamic(def.value, dataModel, ""));
      const path = pointerPath(def.value);
      return (
        <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
          <Show when={label}>
            <span>{label}</span>
          </Show>
          <input
            type={def.enableTime ? "datetime-local" : "date"}
            value={value}
            onInput={(e) => path && ctx.onDataChange?.(path, e.currentTarget.value)}
            class="min-h-[34px] rounded-md border border-[hsl(var(--border-strong))] bg-[hsl(var(--surface-1))] px-2.5 text-sm text-[hsl(var(--text-primary))]"
          />
        </label>
      );
    }

    default:
      return null;
  }
}
