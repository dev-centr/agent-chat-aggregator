import type { JSX } from "@solidjs/web";
import { createSignal, For, Show } from "solid-js";

import { extractVegaBarPoints, resolveContext, resolveDynamic } from "../processor.ts";
import type { A2UIAction, A2UIComponentDef, A2UIMessage } from "../types.ts";
import type { CatalogRenderContext } from "./BasicCatalog.tsx";

function trigger(ctx: CatalogRenderContext, def: A2UIComponentDef, rawAction: unknown, extra?: Record<string, unknown>): void {
  if (!ctx.onAction || !rawAction || typeof rawAction !== "object") return;
  const action = rawAction as A2UIAction;
  if (typeof action.name !== "string") return;
  ctx.onAction({
    surfaceId: ctx.surfaceId,
    componentId: def.id,
    action,
    payload: { ...resolveContext(action.context, ctx.dataModel), ...(extra ?? {}) },
  });
}

function relativeTime(iso: string): string {
  const ts = Date.parse(iso);
  if (!Number.isFinite(ts)) return iso;
  const diffMin = Math.round((Date.now() - ts) / 60000);
  if (diffMin < 1) return "just now";
  if (diffMin < 60) return `${diffMin}m ago`;
  const diffHr = Math.round(diffMin / 60);
  if (diffHr < 48) return `${diffHr}h ago`;
  const diffDay = Math.round(diffHr / 24);
  if (diffDay < 30) return `${diffDay}d ago`;
  return iso.slice(0, 10);
}

/** Render light inline Markdown (bullets, bold, inline code, headings) safely without innerHTML. */
function renderMarkdownBlocks(markdown: string): JSX.Element {
  const lines = markdown.split(/\r?\n/);
  return (
    <div class="flex flex-col gap-1.5 text-sm leading-relaxed text-[hsl(var(--text-primary))]">
      <For each={lines}>
        {(line) => {
          const trimmed = line.trim();
          if (!trimmed) return <div class="h-1" />;
          if (trimmed.startsWith("### ")) {
            return <h4 class="pt-1 text-xs font-semibold uppercase tracking-wide text-[hsl(var(--text-muted))]">{trimmed.slice(4)}</h4>;
          }
          if (trimmed.startsWith("## ")) {
            return <h3 class="pt-1 text-sm font-semibold text-[hsl(var(--text-primary))]">{trimmed.slice(3)}</h3>;
          }
          if (trimmed.startsWith("# ")) {
            return <h3 class="pt-1 text-base font-semibold text-[hsl(var(--text-primary))]">{trimmed.slice(2)}</h3>;
          }
          const isBullet = /^[-*•]\s+/.test(trimmed);
          const content = isBullet ? trimmed.replace(/^[-*•]\s+/, "") : trimmed;
          return (
            <div class={isBullet ? "flex items-start gap-2 pl-1" : ""}>
              <Show when={isBullet}>
                <span class="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-[hsl(var(--border-strong))]" />
              </Show>
              <span class="min-w-0 break-words">{renderInlineMarkdown(content)}</span>
            </div>
          );
        }}
      </For>
    </div>
  );
}

function renderInlineMarkdown(text: string): JSX.Element {
  const parts = text.split(/(`[^`]+`|\*\*[^*]+\*\*)/g);
  return (
    <For each={parts}>
      {(part) => {
        if (part.startsWith("`") && part.endsWith("`") && part.length >= 2) {
          return (
            <code class="rounded bg-[hsl(var(--surface-2))] px-1 py-0.5 font-mono text-[12px] text-[hsl(var(--text-primary))]">
              {part.slice(1, -1)}
            </code>
          );
        }
        if (part.startsWith("**") && part.endsWith("**") && part.length >= 4) {
          return <strong class="font-semibold">{part.slice(2, -2)}</strong>;
        }
        return part;
      }}
    </For>
  );
}

export function renderChangelogComponent(
  def: A2UIComponentDef,
  ctx: CatalogRenderContext,
  renderNestedSurface?: (messages: A2UIMessage[]) => JSX.Element,
): JSX.Element | null {
  const { dataModel } = ctx;

  switch (def.component) {
    case "MetricCard": {
      const label = String(resolveDynamic(def.label, dataModel, ""));
      const value = resolveDynamic(def.value, dataModel, "0");
      const delta = def.delta !== undefined ? String(resolveDynamic(def.delta, dataModel, "")) : "";
      const subtitle = def.subtitle !== undefined ? String(resolveDynamic(def.subtitle, dataModel, "")) : "";
      const accent = String(def.accent ?? "default");
      const clickable = Boolean(def.action && ctx.onAction);
      return (
        <div
          role={clickable ? "button" : undefined}
          tabindex={clickable ? 0 : undefined}
          onClick={() => clickable && trigger(ctx, def, def.action)}
          onKeyDown={(e) => {
            if (clickable && (e.key === "Enter" || e.key === " ")) {
              e.preventDefault();
              trigger(ctx, def, def.action);
            }
          }}
          class={`flex flex-col justify-between gap-1.5 rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))] transition-colors ${
            clickable ? "cursor-pointer hover:bg-[hsl(var(--surface-2))]" : ""
          }`}
        >
          <div class="flex items-center justify-between gap-2">
            <span class="text-xs font-medium text-[hsl(var(--text-muted))]">{label}</span>
            <Show when={delta}>
              <span
                class={`font-mono text-[11px] font-medium ${
                  accent === "positive"
                    ? "text-[hsl(var(--status-running))]"
                    : accent === "warning"
                      ? "text-[hsl(var(--status-push))]"
                      : "text-[hsl(var(--text-muted))]"
                }`}
              >
                {delta}
              </span>
            </Show>
          </div>
          <div class="font-mono text-2xl font-semibold tracking-tight text-[hsl(var(--text-primary))]">
            {String(value)}
          </div>
          <Show when={subtitle}>
            <div class="text-xs text-[hsl(var(--text-muted))]">{subtitle}</div>
          </Show>
        </div>
      );
    }

    case "ActivityBarChart": {
      const title = String(resolveDynamic(def.title ?? "Activity", dataModel, "Activity"));
      const series = (resolveDynamic(def.series, dataModel, []) as Array<{
        date: string;
        entries: number;
        commits?: number;
        unviewed?: number;
      }>) ?? [];
      const height = Math.max(120, Math.min(320, Number(def.height ?? 180)));
      const maxVal = () =>
        Math.max(
          1,
          ...series.map((s) => Math.max(s.entries ?? 0, s.commits ?? 0, s.unviewed ?? 0)),
        );
      return (
        <section class="flex flex-col gap-3 rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
          <div class="flex items-center justify-between gap-2">
            <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">{title}</h3>
            <div class="flex items-center gap-3 font-mono text-[11px] text-[hsl(var(--text-muted))]">
              <span class="inline-flex items-center gap-1.5">
                <span class="h-2 w-2 rounded-sm bg-[hsl(var(--text-primary))]" />
                entries
              </span>
              <span class="inline-flex items-center gap-1.5">
                <span class="h-2 w-2 rounded-sm bg-[hsl(var(--status-running))]" />
                commits
              </span>
            </div>
          </div>
          <Show
            when={series.length > 0}
            fallback={
              <div class="flex h-32 items-center justify-center rounded-md bg-[hsl(var(--surface-2))] text-xs text-[hsl(var(--text-muted))]">
                No activity recorded in this window.
              </div>
            }
          >
            <div class="overflow-x-auto">
              <svg
                viewBox={`0 0 ${Math.max(360, series.length * 36)} ${height}`}
                class="h-auto w-full min-w-[320px]"
                role="img"
                aria-label={title}
              >
                <line
                  x1="0"
                  y1={height - 26}
                  x2={Math.max(360, series.length * 36)}
                  y2={height - 26}
                  stroke="hsl(var(--border-subtle))"
                  stroke-width="1"
                />
                <For each={series}>
                  {(point, idx) => {
                    const chartH = height - 42;
                    const slotW = Math.max(360, series.length * 36) / Math.max(1, series.length);
                    const xCenter = idx() * slotW + slotW / 2;
                    const barW = Math.max(6, Math.min(14, slotW * 0.3));
                    const eH = Math.max(point.entries > 0 ? 4 : 0, (point.entries / maxVal()) * chartH);
                    const cCount = point.commits ?? 0;
                    const cH = Math.max(cCount > 0 ? 4 : 0, (cCount / maxVal()) * chartH);
                    const shortDate = point.date.slice(5);
                    return (
                      <g
                        class={def.action ? "cursor-pointer" : ""}
                        onClick={() => def.action && trigger(ctx, def, def.action, { date: point.date })}
                      >
                        <title>{`${point.date}: ${point.entries} entries, ${cCount} commits, ${point.unviewed ?? 0} unviewed`}</title>
                        <rect
                          x={xCenter - barW - 1}
                          y={height - 26 - eH}
                          width={barW}
                          height={eH}
                          rx="2"
                          fill="hsl(var(--text-primary))"
                          opacity={point.unviewed ? "0.92" : "0.35"}
                        />
                        <rect
                          x={xCenter + 1}
                          y={height - 26 - cH}
                          width={barW}
                          height={cH}
                          rx="2"
                          fill="hsl(var(--status-running))"
                          opacity="0.82"
                        />
                        <Show when={series.length <= 16 || idx() % 2 === 0}>
                          <text
                            x={xCenter}
                            y={height - 10}
                            text-anchor="middle"
                            font-size="10"
                            fill="hsl(var(--text-muted))"
                            font-family="var(--font-mono, monospace)"
                          >
                            {shortDate}
                          </text>
                        </Show>
                      </g>
                    );
                  }}
                </For>
              </svg>
            </div>
          </Show>
        </section>
      );
    }

    case "SparklineChart": {
      const values = (resolveDynamic(def.values, dataModel, []) as number[]) ?? [];
      const h = Number(def.height ?? 32);
      const w = 140;
      const max = Math.max(1, ...values);
      const pts = values
        .map((v, i) => {
          const x = values.length <= 1 ? w / 2 : (i / (values.length - 1)) * w;
          const y = h - 4 - (v / max) * (h - 8);
          return `${x.toFixed(1)},${y.toFixed(1)}`;
        })
        .join(" ");
      return (
        <svg viewBox={`0 0 ${w} ${h}`} class="h-8 w-36" aria-label={String(def.label ?? "sparkline")}>
          <Show when={values.length > 0}>
            <polyline fill="none" stroke="hsl(var(--text-primary))" stroke-width="1.5" points={pts} />
          </Show>
        </svg>
      );
    }

    case "BreakdownChart": {
      const title = String(resolveDynamic(def.title ?? "Breakdown", dataModel, "Breakdown"));
      const items = (resolveDynamic(def.items, dataModel, []) as Array<{
        label: string;
        value: number;
        unviewed?: number;
        key?: string;
      }>) ?? [];
      const maxVal = () => Math.max(1, ...items.map((i) => i.value ?? 0));
      return (
        <section class="flex flex-col gap-3 rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
          <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">{title}</h3>
          <Show
            when={items.length > 0}
            fallback={<p class="text-xs text-[hsl(var(--text-muted))]">No items yet.</p>}
          >
            <div class="flex flex-col gap-2">
              <For each={items}>
                {(item) => {
                  const pct = Math.max(4, Math.round(((item.value ?? 0) / maxVal()) * 100));
                  return (
                    <button
                      type="button"
                      onClick={() => def.action && trigger(ctx, def, def.action, { key: item.key ?? item.label, label: item.label })}
                      class="group flex flex-col gap-1 rounded-md p-1.5 text-left transition-colors hover:bg-[hsl(var(--surface-2))]"
                    >
                      <div class="flex items-center justify-between gap-2 text-xs">
                        <span class="truncate font-medium text-[hsl(var(--text-primary))]">{item.label}</span>
                        <span class="shrink-0 font-mono text-[11px] text-[hsl(var(--text-muted))]">
                          {item.value}
                          <Show when={item.unviewed && item.unviewed > 0}>
                            <span class="ml-1.5 text-[hsl(var(--status-running))]">{item.unviewed} new</span>
                          </Show>
                        </span>
                      </div>
                      <div class="h-1.5 w-full overflow-hidden rounded-full bg-[hsl(var(--surface-2))]">
                        <div
                          class="h-full rounded-full bg-[hsl(var(--text-primary))] opacity-75 transition-all group-hover:opacity-100"
                          style={{ width: `${pct}%` }}
                        />
                      </div>
                    </button>
                  );
                }}
              </For>
            </div>
          </Show>
        </section>
      );
    }

    case "DiffStat": {
      const files = Number(resolveDynamic(def.filesChanged, dataModel, 0));
      const add = Number(resolveDynamic(def.additions, dataModel, 0));
      const del = Number(resolveDynamic(def.deletions, dataModel, 0));
      return (
        <span class="inline-flex items-center gap-2 font-mono text-[11px] text-[hsl(var(--text-muted))]">
          <span>{files} {files === 1 ? "file" : "files"}</span>
          <span class="text-[hsl(var(--status-running))]">+{add}</span>
          <span class="text-[hsl(var(--status-error))]">-{del}</span>
        </span>
      );
    }

    case "CommitPill": {
      const sha = String(resolveDynamic(def.sha, dataModel, "")).slice(0, 7);
      const repo = String(resolveDynamic(def.repo, dataModel, ""));
      const message = String(resolveDynamic(def.message ?? "", dataModel, ""));
      const url = String(resolveDynamic(def.url ?? "", dataModel, ""));
      const body = (
        <span class="inline-flex max-w-full items-center gap-1.5 rounded bg-[hsl(var(--surface-2))] px-2 py-1 font-mono text-[11px] text-[hsl(var(--text-primary))]">
          <span class="font-semibold text-[hsl(var(--status-running))]">{sha}</span>
          <Show when={repo}>
            <span class="text-[hsl(var(--text-muted))]">{repo}</span>
          </Show>
          <Show when={message}>
            <span class="truncate font-sans text-[hsl(var(--text-muted))]">{message}</span>
          </Show>
        </span>
      );
      return url ? (
        <a href={url} target="_blank" rel="noreferrer" class="no-underline hover:opacity-85">
          {body}
        </a>
      ) : (
        body
      );
    }

    case "TopicBreadcrumb": {
      const path = String(resolveDynamic(def.path, dataModel, ""));
      const status = String(resolveDynamic(def.status ?? "", dataModel, ""));
      const segments = path.split("/").filter(Boolean);
      return (
        <nav aria-label="Topic path" class="flex flex-wrap items-center gap-1 font-mono text-xs">
          <For each={segments}>
            {(seg, idx) => {
              const prefix = segments.slice(0, idx() + 1).join("/");
              return (
                <>
                  <Show when={idx() > 0}>
                    <span class="text-[hsl(var(--text-muted))]">/</span>
                  </Show>
                  <button
                    type="button"
                    onClick={() => def.action && trigger(ctx, def, def.action, { topicPath: prefix })}
                    class={`rounded px-1.5 py-0.5 transition-colors hover:bg-[hsl(var(--surface-2))] ${
                      idx() === segments.length - 1
                        ? "font-semibold text-[hsl(var(--text-primary))]"
                        : "text-[hsl(var(--text-muted))]"
                    }`}
                  >
                    {seg}
                  </button>
                </>
              );
            }}
          </For>
          <Show when={status}>
            <span class="ml-1.5 rounded bg-[hsl(var(--surface-2))] px-1.5 py-0.5 text-[10px] font-medium text-[hsl(var(--text-muted))]">
              {status}
            </span>
          </Show>
        </nav>
      );
    }

    case "BadgeStrip": {
      const items = (resolveDynamic(def.items, dataModel, []) as Array<{
        label: string;
        tone?: string;
        kind?: string;
      }>) ?? [];
      return (
        <div class="flex flex-wrap items-center gap-1.5">
          <For each={items}>
            {(item) => (
              <span
                class={`inline-flex items-center rounded px-1.5 py-0.5 font-mono text-[11px] ${
                  item.tone === "positive"
                    ? "bg-[hsl(var(--status-running)/0.14)] text-[hsl(var(--status-running))]"
                    : item.tone === "warning"
                      ? "bg-[hsl(var(--status-push)/0.14)] text-[hsl(var(--status-push))]"
                      : item.tone === "error"
                        ? "bg-[hsl(var(--status-error)/0.14)] text-[hsl(var(--status-error))]"
                        : "bg-[hsl(var(--surface-2))] text-[hsl(var(--text-muted))]"
                }`}
              >
                {item.label}
              </span>
            )}
          </For>
        </div>
      );
    }

    case "CodeBlock": {
      const code = String(resolveDynamic(def.code, dataModel, ""));
      const filename = String(resolveDynamic(def.filename ?? "", dataModel, ""));
      const lang = String(resolveDynamic(def.language ?? "", dataModel, ""));
      return (
        <div class="overflow-hidden rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--terminal))]">
          <Show when={filename || lang}>
            <div class="flex items-center justify-between border-b border-[hsl(var(--border-subtle))] px-3 py-1.5 font-mono text-[11px] text-[hsl(var(--terminal-muted))]">
              <span>{filename || lang}</span>
              <Show when={filename && lang}>
                <span>{lang}</span>
              </Show>
            </div>
          </Show>
          <pre class="overflow-x-auto p-3 font-mono text-xs leading-relaxed text-[hsl(var(--terminal-foreground))]">
            <code>{code}</code>
          </pre>
        </div>
      );
    }

    case "StatusBanner": {
      const tone = String(def.tone ?? "neutral");
      const title = String(resolveDynamic(def.title ?? "", dataModel, ""));
      const message = String(resolveDynamic(def.message ?? "", dataModel, ""));
      return (
        <div
          class={`flex flex-wrap items-center justify-between gap-3 rounded-lg p-3.5 ring-1 ring-inset ${
            tone === "error"
              ? "bg-[hsl(var(--status-error)/0.08)] ring-[hsl(var(--status-error)/0.35)]"
              : tone === "warning"
                ? "bg-[hsl(var(--status-push)/0.08)] ring-[hsl(var(--status-push)/0.35)]"
                : tone === "success"
                  ? "bg-[hsl(var(--status-running)/0.08)] ring-[hsl(var(--status-running)/0.35)]"
                  : "bg-[hsl(var(--surface-2))] ring-[hsl(var(--border-subtle))]"
          }`}
        >
          <div class="min-w-0">
            <Show when={title}>
              <div class="text-xs font-semibold text-[hsl(var(--text-primary))]">{title}</div>
            </Show>
            <div class="text-xs text-[hsl(var(--text-muted))]">{message}</div>
          </div>
          <Show when={def.action}>
            {(act) => (
              <button
                type="button"
                onClick={() => trigger(ctx, def, act())}
                class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-2.5 py-1 text-xs font-medium text-[hsl(var(--text-primary))] hover:bg-[hsl(var(--surface-3))]"
              >
                {String((act() as A2UIAction).label ?? "Open")}
              </button>
            )}
          </Show>
        </div>
      );
    }

    case "TimelineEntry": {
      const entryHash = String(resolveDynamic(def.entryHash, dataModel, ""));
      const title = String(resolveDynamic(def.title, dataModel, ""));
      const summary = String(resolveDynamic(def.summary ?? "", dataModel, ""));
      const bodyMd = String(resolveDynamic(def.bodyMarkdown ?? "", dataModel, ""));
      const primaryTopic = String(resolveDynamic(def.primaryTopic, dataModel, ""));
      const alsoIn = (resolveDynamic(def.alsoIn, dataModel, []) as string[]) ?? [];
      const harness = String(resolveDynamic(def.harness ?? "", dataModel, ""));
      const model = String(resolveDynamic(def.model ?? "", dataModel, ""));
      const machine = String(resolveDynamic(def.machine ?? "", dataModel, ""));
      const storeBadges = (resolveDynamic(def.storeBadges, dataModel, []) as string[]) ?? [];
      const createdAt = String(resolveDynamic(def.createdAt ?? "", dataModel, ""));
      const viewed = Boolean(resolveDynamic(def.viewed, dataModel, false));
      const commits = (resolveDynamic(def.commits, dataModel, []) as Array<{
        sha: string;
        repo?: string;
        message?: string;
        url?: string;
      }>) ?? [];
      const diffStats = resolveDynamic(def.diffStats, dataModel, null) as {
        filesChanged?: number;
        additions?: number;
        deletions?: number;
      } | null;
      const nested = def.nestedSurface as { messages?: A2UIMessage[] } | A2UIMessage[] | undefined;
      const nestedMessages = Array.isArray(nested)
        ? nested
        : nested && Array.isArray(nested.messages)
          ? nested.messages
          : [];
      const [expanded, setExpanded] = createSignal(Boolean(def.expanded));
      const actions = Array.isArray(def.actions) ? (def.actions as A2UIAction[]) : [];

      return (
        <article
          class={`flex flex-col gap-3 rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset transition-colors ${
            viewed
              ? "ring-[hsl(var(--border-subtle))]"
              : "ring-[hsl(var(--border-strong))]"
          }`}
        >
          <div class="flex flex-wrap items-start justify-between gap-2">
            <div class="min-w-0 flex-1">
              <div class="mb-1 flex flex-wrap items-center gap-2">
                <Show when={!viewed}>
                  <span
                    class="inline-block h-2 w-2 rounded-full bg-[hsl(var(--status-running))]"
                    title="Unviewed"
                  />
                </Show>
                <button
                  type="button"
                  onClick={() => trigger(ctx, def, { name: "open_topic", context: { topicPath: primaryTopic } })}
                  class="font-mono text-[11px] font-medium text-[hsl(var(--text-muted))] hover:text-[hsl(var(--text-primary))] hover:underline"
                >
                  {primaryTopic}
                </button>
                <Show when={createdAt}>
                  <span class="font-mono text-[11px] text-[hsl(var(--text-muted))]" title={createdAt}>
                    {relativeTime(createdAt)}
                  </span>
                </Show>
              </div>
              <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">{title}</h3>
              <Show when={summary}>
                <p class="mt-1 text-xs leading-relaxed text-[hsl(var(--text-muted))]">{summary}</p>
              </Show>
            </div>
            <Show when={diffStats && (diffStats.filesChanged || diffStats.additions || diffStats.deletions)}>
              <span class="inline-flex shrink-0 items-center gap-1.5 rounded bg-[hsl(var(--surface-2))] px-2 py-1 font-mono text-[11px] text-[hsl(var(--text-muted))]">
                <span>{diffStats!.filesChanged ?? 0}f</span>
                <span class="text-[hsl(var(--status-running))]">+{diffStats!.additions ?? 0}</span>
                <span class="text-[hsl(var(--status-error))]">-{diffStats!.deletions ?? 0}</span>
              </span>
            </Show>
          </div>

          <div class="flex flex-wrap items-center gap-1.5">
            <Show when={harness}>
              <span class="rounded bg-[hsl(var(--surface-2))] px-1.5 py-0.5 font-mono text-[11px] text-[hsl(var(--text-primary))]">
                {harness}
              </span>
            </Show>
            <Show when={model}>
              <span class="rounded bg-[hsl(var(--surface-2))] px-1.5 py-0.5 font-mono text-[11px] text-[hsl(var(--text-muted))]">
                {model}
              </span>
            </Show>
            <Show when={machine}>
              <span class="rounded bg-[hsl(var(--surface-2))] px-1.5 py-0.5 font-mono text-[11px] text-[hsl(var(--text-muted))]">
                {machine}
              </span>
            </Show>
            <For each={storeBadges}>
              {(sb) => (
                <span class="rounded bg-[hsl(var(--surface-2))] px-1.5 py-0.5 font-mono text-[11px] text-[hsl(var(--text-muted))]">
                  store:{sb}
                </span>
              )}
            </For>
            <For each={alsoIn}>
              {(topic) => (
                <button
                  type="button"
                  onClick={() => trigger(ctx, def, { name: "open_topic", context: { topicPath: topic } })}
                  class="rounded border border-[hsl(var(--border-subtle))] px-1.5 py-0.5 font-mono text-[11px] text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                >
                  +{topic}
                </button>
              )}
            </For>
          </div>

          <Show when={commits.length > 0}>
            <div class="flex flex-wrap gap-1.5">
              <For each={commits}>
                {(c) => (
                  <span class="inline-flex max-w-full items-center gap-1.5 rounded bg-[hsl(var(--surface-2))] px-2 py-0.5 font-mono text-[11px]">
                    <span class="font-semibold text-[hsl(var(--status-running))]">{c.sha.slice(0, 7)}</span>
                    <Show when={c.repo}>
                      <span class="text-[hsl(var(--text-muted))]">{c.repo}</span>
                    </Show>
                    <Show when={c.message}>
                      <span class="truncate font-sans text-[hsl(var(--text-muted))]">{c.message}</span>
                    </Show>
                  </span>
                )}
              </For>
            </div>
          </Show>

          <Show when={expanded() && bodyMd}>
            <div class="rounded-md bg-[hsl(var(--surface-0))] p-3">{renderMarkdownBlocks(bodyMd)}</div>
          </Show>

          <Show when={expanded() && nestedMessages.length > 0 && renderNestedSurface}>
            <div class="rounded-md bg-[hsl(var(--surface-0))] p-3">{renderNestedSurface!(nestedMessages)}</div>
          </Show>

          <div class="flex flex-wrap items-center justify-between gap-2 border-t border-[hsl(var(--border-subtle))] pt-2.5">
            <div class="flex items-center gap-2">
              <Show when={bodyMd || nestedMessages.length > 0}>
                <button
                  type="button"
                  onClick={() => setExpanded(!expanded())}
                  class="rounded-md px-2 py-1 text-xs font-medium text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                >
                  {expanded() ? "Collapse details" : "Expand details"}
                </button>
              </Show>
              <button
                type="button"
                onClick={() => trigger(ctx, def, { name: "open_entry", context: { entryHash } })}
                class="rounded-md px-2 py-1 text-xs font-medium text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
              >
                Open page
              </button>
            </div>
            <div class="flex items-center gap-2">
              <For each={actions}>
                {(act) => (
                  <button
                    type="button"
                    onClick={() => trigger(ctx, def, act)}
                    class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-2))] px-2.5 py-1 text-xs font-medium text-[hsl(var(--text-primary))] hover:bg-[hsl(var(--surface-3))]"
                  >
                    {act.label ?? act.name}
                  </button>
                )}
              </For>
              <button
                type="button"
                onClick={() =>
                  trigger(ctx, def, {
                    name: viewed ? "mark_unviewed" : "mark_viewed",
                    context: { entryHash },
                  })
                }
                class={`rounded-md px-2.5 py-1 text-xs font-medium transition-colors ${
                  viewed
                    ? "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                    : "bg-[hsl(var(--copper))] text-[hsl(var(--copper-ink))] hover:opacity-90"
                }`}
              >
                {viewed ? "Viewed" : "Mark viewed"}
              </button>
            </div>
          </div>
        </article>
      );
    }

    case "VegaChart": {
      const spec = resolveDynamic(def.spec, dataModel, null);
      const pts = extractVegaBarPoints(spec);
      const height = Math.max(120, Number(def.height ?? 180));
      const maxVal = Math.max(1, ...pts.map((p) => p.value));
      return (
        <section class="rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
          <Show
            when={pts.length > 0}
            fallback={<div class="text-xs text-[hsl(var(--text-muted))]">No VegaChart data points.</div>}
          >
            <svg viewBox={`0 0 ${Math.max(320, pts.length * 42)} ${height}`} class="h-auto w-full">
              <For each={pts}>
                {(pt, i) => {
                  const slot = Math.max(320, pts.length * 42) / Math.max(1, pts.length);
                  const bh = Math.max(4, (pt.value / maxVal) * (height - 40));
                  return (
                    <g>
                      <title>{`${pt.label}: ${pt.value}`}</title>
                      <rect
                        x={i() * slot + slot * 0.2}
                        y={height - 26 - bh}
                        width={slot * 0.6}
                        height={bh}
                        rx="2"
                        fill="hsl(var(--text-primary))"
                      />
                      <text
                        x={i() * slot + slot / 2}
                        y={height - 10}
                        text-anchor="middle"
                        font-size="10"
                        fill="hsl(var(--text-muted))"
                      >
                        {pt.label}
                      </text>
                    </g>
                  );
                }}
              </For>
            </svg>
          </Show>
        </section>
      );
    }

    case "HierarchyTree": {
      const nodes = (resolveDynamic(def.nodes, dataModel, []) as Array<{
        path: string;
        label: string;
        count?: number;
        unviewed?: number;
        status?: string;
        children?: Array<unknown>;
      }>) ?? [];
      const selected = String(resolveDynamic(def.selectedPath ?? "", dataModel, ""));
      const renderNodes = (list: typeof nodes, depth: number): JSX.Element => (
        <ul class="flex flex-col gap-0.5" style={{ "padding-left": depth > 0 ? "0.75rem" : "0" }}>
          <For each={list}>
            {(node) => (
              <li>
                <button
                  type="button"
                  onClick={() => def.action && trigger(ctx, def, def.action, { topicPath: node.path })}
                  class={`flex w-full items-center justify-between gap-2 rounded-md px-2 py-1 text-left text-xs transition-colors ${
                    selected === node.path
                      ? "bg-[hsl(var(--surface-3))] font-medium text-[hsl(var(--text-primary))]"
                      : "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
                  }`}
                >
                  <span class="truncate">{node.label}</span>
                  <span class="shrink-0 font-mono text-[11px]">
                    <Show when={node.unviewed && node.unviewed > 0} fallback={node.count ?? 0}>
                      <span class="text-[hsl(var(--status-running))]">{node.unviewed}</span>
                    </Show>
                  </span>
                </button>
                <Show when={Array.isArray(node.children) && node.children.length > 0}>
                  {renderNodes(node.children as typeof nodes, depth + 1)}
                </Show>
              </li>
            )}
          </For>
        </ul>
      );
      return <nav class="flex flex-col gap-1">{renderNodes(nodes, 0)}</nav>;
    }

    default:
      return null;
  }
}
