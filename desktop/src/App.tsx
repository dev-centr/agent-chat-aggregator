import { createEffect, createSignal, For, onSettled, Show } from "solid-js";
import { A2UISurface, type A2UIActionEvent } from "@a2ui/solid";

import {
  apiRequest,
  buildQuery,
  subscribeEvents,
  type Lens,
  type StatusResponse,
  type StoreConfig,
  type SurfaceResponse,
  type TreeNode,
} from "~/lib/api";
import { currentThemeMode, initTheme, toggleThemeMode } from "~/lib/theme";
import { registerWebMCPTools } from "~/lib/webmcp";
import { Button } from "~/components/ui/button";
import { Badge } from "~/components/ui/badge";
import { Input } from "~/components/ui/primitives";
import { ThemePanel } from "~/components/ThemePanel";
import { UpdatesDiagnosticsBox } from "~/components/UpdatesDiagnosticsBox";
import { markWhatsNewSeen, shouldAutoShowWhatsNew, WhatsNewPanel } from "~/components/WhatsNewPanel";
import { FileEntryModal, StoresModal } from "~/components/Modals";

type ViewMode = "home" | "topic" | "entry" | "settings";
type SettingsTab = "theme" | "updates" | "whats-new";

function SunMoonIcon() {
  return (
    <Show
      when={currentThemeMode() === "dark"}
      fallback={
        <svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
          <path d="M21 12.79A9 9 0 1 1 11.21 3a7 7 0 0 0 9.79 9.79z" />
        </svg>
      }
    >
      <svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
        <circle cx="12" cy="12" r="4" />
        <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41" />
      </svg>
    </Show>
  );
}

export default function App() {
  const [view, setView] = createSignal<ViewMode>("home");
  const [settingsTab, setSettingsTab] = createSignal<SettingsTab>("theme");
  const [lens, setLens] = createSignal<Lens>("topic");
  const [selectedTopic, setSelectedTopic] = createSignal("");
  const [selectedEntry, setSelectedEntry] = createSignal("");
  const [search, setSearch] = createSignal("");
  const [unviewedOnly, setUnviewedOnly] = createSignal(false);

  const [status, setStatus] = createSignal<StatusResponse | null>(null);
  const [stores, setStores] = createSignal<StoreConfig[]>([]);
  const [treeNodes, setTreeNodes] = createSignal<TreeNode[]>([]);
  const [surface, setSurface] = createSignal<SurfaceResponse | null>(null);
  const [loading, setLoading] = createSignal(true);
  const [errorMsg, setErrorMsg] = createSignal("");
  const [toast, setToast] = createSignal("");
  const [showInspector, setShowInspector] = createSignal(false);
  const [showStores, setShowStores] = createSignal(false);
  const [showFileModal, setShowFileModal] = createSignal(false);
  const [sidebarOpen, setSidebarOpen] = createSignal(false);

  const showToast = (msg: string) => {
    setToast(msg);
    setTimeout(() => {
      if (toast() === msg) setToast("");
    }, 3200);
  };

  const subscribedIdsParam = () => {
    const subs = stores().filter((s) => s.subscribed).map((s) => s.id);
    return subs.length ? subs.join(",") : undefined;
  };

  const loadMetadata = async () => {
    const st = await apiRequest<StatusResponse>("GET", "/v1/status");
    setStatus(st);
    setStores(st.stores);
    const tr = await apiRequest<{ nodes: TreeNode[] }>(
      "GET",
      `/v1/tree${buildQuery({ lens: lens(), stores: st.stores.filter((s) => s.subscribed).map((s) => s.id).join(",") })}`,
    );
    setTreeNodes(tr.nodes ?? []);
  };

  const loadSurface = async () => {
    setLoading(true);
    setErrorMsg("");
    try {
      const storeCsv = subscribedIdsParam();
      if (view() === "home") {
        const s = await apiRequest<SurfaceResponse>("GET", `/v1/surfaces/home${buildQuery({ days: 14, stores: storeCsv })}`);
        setSurface(s);
      } else if (view() === "topic") {
        const s = await apiRequest<SurfaceResponse>(
          "GET",
          `/v1/surfaces/topic${buildQuery({
            lens: lens(),
            path: selectedTopic(),
            q: search().trim() || undefined,
            unviewed: unviewedOnly() ? 1 : undefined,
            stores: storeCsv,
          })}`,
        );
        setSurface(s);
      } else if (view() === "entry" && selectedEntry()) {
        const s = await apiRequest<SurfaceResponse>("GET", `/v1/surfaces/entry/${encodeURIComponent(selectedEntry())}`);
        setSurface(s);
      }
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : "Could not reach engine.");
    } finally {
      setLoading(false);
    }
  };

  const refreshAll = async () => {
    try {
      await loadMetadata();
      await loadSurface();
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : "Engine unavailable.");
      setLoading(false);
    }
  };

  const handleSync = async () => {
    showToast("Syncing subscribed stores...");
    try {
      await apiRequest("POST", "/v1/sync", {});
      await refreshAll();
      showToast("Sync complete.");
    } catch (e) {
      showToast(e instanceof Error ? e.message : "Sync failed.");
    }
  };

  const handleIngest = async () => {
    showToast("Importing recent sessions from Chat Atlas...");
    try {
      const res = await apiRequest<{ imported: number; skipped: number }>("POST", "/v1/ingest/chat-atlas", { sinceDays: 14 });
      await refreshAll();
      showToast(`Imported ${res.imported} sessions (${res.skipped} already indexed).`);
    } catch (e) {
      showToast(e instanceof Error ? e.message : "Chat Atlas ingest failed.");
    }
  };

  const handleAction = async (ev: A2UIActionEvent) => {
    const name = ev.action.name;
    if (name === "open_topic") {
      const tp = String(ev.payload.topicPath ?? "");
      setSelectedTopic(tp);
      setView("topic");
      setSidebarOpen(false);
      await loadSurface();
    } else if (name === "open_scope") {
      setLens("topic");
      setSelectedTopic(String(ev.payload.key ?? ""));
      setView("topic");
      await refreshAll();
    } else if (name === "open_harness") {
      setLens("harness");
      setSelectedTopic(String(ev.payload.key ?? ""));
      setView("topic");
      await refreshAll();
    } else if (name === "open_entry") {
      setSelectedEntry(String(ev.payload.entryHash ?? ""));
      setView("entry");
      await loadSurface();
    } else if (name === "mark_viewed" || name === "mark_unviewed") {
      await apiRequest("POST", "/v1/entries/view", {
        entryHash: ev.payload.entryHash,
        viewed: name === "mark_viewed",
      });
      await refreshAll();
    } else if (name === "filter_unviewed") {
      setUnviewedOnly(true);
      setSelectedTopic("");
      setView("topic");
      await loadSurface();
    } else if (name === "open_stores") {
      setShowStores(true);
    } else if (name === "ingest_chat_atlas") {
      await handleIngest();
    }
  };

  const handleJumpSetting = (targetId: string) => {
    setView("settings");
    if (targetId === "settings-updates") setSettingsTab("updates");
    else if (targetId === "settings-theme") setSettingsTab("theme");
    requestAnimationFrame(() => {
      document.getElementById(targetId)?.scrollIntoView({ behavior: "smooth", block: "start" });
    });
  };

  onSettled(() => {
    const disposeTheme = initTheme();

    if (shouldAutoShowWhatsNew()) {
      setView("settings");
      setSettingsTab("whats-new");
      markWhatsNewSeen();
    }

    void refreshAll();

    let disposeEvents: (() => void) | null = null;
    void subscribeEvents((kind) => {
      if (kind === "entry.filed" || kind === "entry.viewed" || kind === "store.synced" || kind === "topic.updated" || kind === "stores.changed") {
        void refreshAll();
      }
    }).then((fn) => {
      disposeEvents = fn;
    });

    registerWebMCPTools({
      setLens: (l) => {
        setLens(l);
        void refreshAll();
      },
      openHome: () => {
        setView("home");
        void loadSurface();
      },
      openTopic: (tp) => {
        setSelectedTopic(tp);
        setView("topic");
        void loadSurface();
      },
      syncAll: () => apiRequest("POST", "/v1/sync", {}),
      markEntryViewed: (hash, viewed) => apiRequest("POST", "/v1/entries/view", { entryHash: hash, viewed }),
      markTopicViewed: (tp) => apiRequest("POST", "/v1/topics/view", { path: tp }),
      removeStore: (id) => apiRequest("POST", "/v1/stores/remove", { id }),
    });

    return () => {
      disposeTheme();
      disposeEvents?.();
    };
  });

  createEffect(
    () => lens(),
    (l) => {
      if (status()) {
        void apiRequest<{ nodes: TreeNode[] }>("GET", `/v1/tree${buildQuery({ lens: l, stores: subscribedIdsParam() })}`)
          .then((tr) => setTreeNodes(tr.nodes ?? []))
          .catch(() => {});
      }
    },
  );

  const renderTree = (nodes: TreeNode[], depth = 0) => (
    <ul class="flex flex-col gap-0.5" style={{ "padding-left": depth > 0 ? "0.75rem" : "0" }}>
      <For each={nodes}>
        {(n) => (
          <li>
            <button
              type="button"
              onClick={() => {
                setSelectedTopic(n.path);
                setView("topic");
                setSidebarOpen(false);
                void loadSurface();
              }}
              class={`flex w-full items-center justify-between gap-2 rounded-md px-2 py-1 text-left text-xs transition-colors ${
                view() === "topic" && selectedTopic() === n.path
                  ? "bg-[hsl(var(--surface-3))] font-medium text-[hsl(var(--text-primary))]"
                  : "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
              }`}
            >
              <span class="flex min-w-0 items-center gap-1.5">
                <span
                  class={`h-1.5 w-1.5 shrink-0 rounded-full ${
                    n.status === "concreted" ? "bg-[hsl(var(--text-primary))]" : "border border-[hsl(var(--border-strong))]"
                  }`}
                  title={n.status === "concreted" ? "Concreted topic" : "Emerging topic"}
                />
                <span class="truncate">{n.label}</span>
              </span>
              <Show when={n.unviewed > 0} fallback={<span class="shrink-0 font-mono text-[11px]">{n.count}</span>}>
                <span class="shrink-0 rounded bg-[hsl(var(--status-running)/0.14)] px-1 font-mono text-[11px] text-[hsl(var(--status-running))]">
                  {n.unviewed}
                </span>
              </Show>
            </button>
            <Show when={n.children.length > 0}>{renderTree(n.children, depth + 1)}</Show>
          </li>
        )}
      </For>
    </ul>
  );

  return (
    <div data-ui-check-page="workspace" class="flex h-screen flex-col overflow-hidden bg-[hsl(var(--surface-0))] text-[hsl(var(--text-primary))]">
      {/* Header */}
      <header class="flex h-13 shrink-0 items-center justify-between gap-2 border-b border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-4">
        <div class="flex min-w-0 items-center gap-2.5">
          <button
            type="button"
            class="inline-flex h-8 w-8 items-center justify-center rounded-md text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] lg:hidden"
            aria-label="Toggle navigation"
            onClick={() => setSidebarOpen(!sidebarOpen())}
          >
            ☰
          </button>
          <button
            type="button"
            onClick={() => {
              setView("home");
              void loadSurface();
            }}
            class="flex items-center gap-2 rounded-md px-1 py-0.5 text-left"
          >
            <img src="/favicon.svg" alt="" class="h-6 w-6 shrink-0" />
            <span class="truncate text-sm font-semibold tracking-tight text-[hsl(var(--text-primary))]">
              Agent Chat Aggregator
            </span>
          </button>
          <div class="hidden items-center gap-0.5 rounded-md bg-[hsl(var(--surface-2))] p-0.5 sm:flex" role="tablist" aria-label="Hierarchy lens">
            <For each={["topic", "harness", "machine"] as Lens[]}>
              {(l) => (
                <button
                  type="button"
                  role="tab"
                  aria-selected={lens() === l ? "true" : "false"}
                  onClick={() => {
                    setLens(l);
                    setSelectedTopic("");
                    if (view() === "topic") void loadSurface();
                  }}
                  class={`rounded px-2.5 py-1 text-xs font-medium capitalize transition-colors ${
                    lens() === l
                      ? "bg-[hsl(var(--surface-1))] text-[hsl(var(--text-primary))]"
                      : "text-[hsl(var(--text-muted))] hover:text-[hsl(var(--text-primary))]"
                  }`}
                >
                  By {l}
                </button>
              )}
            </For>
          </div>
        </div>

        <div class="flex items-center gap-1.5">
          <form
            class="hidden md:flex"
            onSubmit={(e) => {
              e.preventDefault();
              setView("topic");
              void loadSurface();
            }}
          >
            <Input
              type="search"
              placeholder="Search updates..."
              value={search()}
              onInput={(e) => setSearch(e.currentTarget.value)}
              class="w-44 text-base sm:text-xs"
            />
          </form>
          <Button size="sm" variant="ghost" class="hidden sm:inline-flex" onClick={() => setShowStores(true)}>
            Stores ({stores().filter((s) => s.subscribed).length})
          </Button>
          <Button size="sm" variant="ghost" class="hidden sm:inline-flex" onClick={handleSync}>
            Sync
          </Button>
          <Button size="sm" variant="default" onClick={() => setShowFileModal(true)}>
            + File
          </Button>
          <Button
            size="icon"
            variant="ghost"
            aria-label="Inspect A2UI JSON"
            title="Inspect live A2UI v1.0 JSON"
            onClick={() => setShowInspector(!showInspector())}
          >
            <span class="font-mono text-[11px]">{`{}`}</span>
          </Button>
          <Button
            size="icon"
            variant="ghost"
            aria-label="Toggle light and dark theme"
            title="Toggle light / dark theme"
            onClick={toggleThemeMode}
          >
            <SunMoonIcon />
          </Button>
          <Button
            size="icon"
            variant="ghost"
            aria-label="Open settings"
            title="Settings"
            onClick={() => {
              setView("settings");
              setSettingsTab("theme");
            }}
          >
            <svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
              <circle cx="12" cy="12" r="3" />
              <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.01a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.01a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
            </svg>
          </Button>
        </div>
      </header>

      {/* Main Layout */}
      <div class="flex min-h-0 flex-1 overflow-hidden">
        {/* Sidebar */}
        <aside
          class={`${
            sidebarOpen() ? "flex absolute inset-y-13 left-0 z-30 shadow-lg" : "hidden"
          } w-64 shrink-0 flex-col gap-4 overflow-y-auto border-r border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] p-3.5 lg:static lg:flex lg:shadow-none`}
        >
          <div class="flex flex-col gap-1">
            <button
              type="button"
              onClick={() => {
                setView("home");
                setSidebarOpen(false);
                void loadSurface();
              }}
              class={`flex items-center justify-between rounded-md px-2.5 py-1.5 text-xs font-medium ${
                view() === "home"
                  ? "bg-[hsl(var(--surface-3))] text-[hsl(var(--text-primary))]"
                  : "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
              }`}
            >
              <span>Home Analytics</span>
              <Show when={status()?.analytics.unviewedEntries}>
                {(n) => <Badge tone="positive">{n()}</Badge>}
              </Show>
            </button>
            <button
              type="button"
              onClick={() => {
                setUnviewedOnly(!unviewedOnly());
                setSelectedTopic("");
                setView("topic");
                setSidebarOpen(false);
                void loadSurface();
              }}
              class={`flex items-center justify-between rounded-md px-2.5 py-1.5 text-xs font-medium ${
                view() === "topic" && unviewedOnly()
                  ? "bg-[hsl(var(--surface-3))] text-[hsl(var(--text-primary))]"
                  : "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
              }`}
            >
              <span>Unviewed Queue</span>
              <span class="font-mono text-[11px]">{status()?.analytics.unviewedEntries ?? 0}</span>
            </button>
            <button
              type="button"
              onClick={handleIngest}
              class="flex items-center justify-between rounded-md px-2.5 py-1.5 text-xs font-medium text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]"
            >
              <span>Ingest Chat Atlas</span>
              <span class="font-mono text-[10px]">14d</span>
            </button>
          </div>

          <div class="border-t border-[hsl(var(--border-subtle))] pt-3">
            <div class="mb-1.5 flex items-center justify-between px-1">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-[hsl(var(--text-muted))]">Stores</span>
              <button type="button" onClick={() => setShowStores(true)} class="text-[11px] text-[hsl(var(--text-muted))] hover:text-[hsl(var(--text-primary))]">
                Manage
              </button>
            </div>
            <div class="flex flex-col gap-1">
              <For each={stores()}>
                {(s) => (
                  <label class="flex cursor-pointer items-center justify-between rounded-md px-2 py-1 text-xs hover:bg-[hsl(var(--surface-2))]">
                    <span class="flex min-w-0 items-center gap-2">
                      <input
                        type="checkbox"
                        checked={s.subscribed}
                        onChange={async () => {
                          await apiRequest("POST", "/v1/stores/subscribe", { id: s.id, subscribed: !s.subscribed });
                          await refreshAll();
                        }}
                        class="h-3.5 w-3.5 accent-[hsl(var(--copper))]"
                      />
                      <span class="truncate text-[hsl(var(--text-primary))]">{s.label}</span>
                    </span>
                    <span class="shrink-0 font-mono text-[10px] text-[hsl(var(--text-muted))]">{s.level}</span>
                  </label>
                )}
              </For>
            </div>
          </div>

          <div class="border-t border-[hsl(var(--border-subtle))] pt-3">
            <div class="mb-1.5 flex items-center justify-between px-1">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-[hsl(var(--text-muted))]">
                By {lens()}
              </span>
              <Show when={selectedTopic()}>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedTopic("");
                    void loadSurface();
                  }}
                  class="text-[11px] text-[hsl(var(--text-muted))] hover:text-[hsl(var(--text-primary))]"
                >
                  Clear
                </button>
              </Show>
            </div>
            <Show
              when={treeNodes().length > 0}
              fallback={<p class="px-2 text-xs text-[hsl(var(--text-muted))]">No topics filed yet.</p>}
            >
              {renderTree(treeNodes())}
            </Show>
          </div>
        </aside>

        {/* Primary Content */}
        <main class="min-w-0 flex-1 overflow-y-auto p-4 sm:p-6">
          <div class="mx-auto flex max-w-5xl flex-col gap-4">
            <Show when={errorMsg()}>
              <div class="rounded-lg bg-[hsl(var(--status-error)/0.1)] p-3 text-xs text-[hsl(var(--status-error))] ring-1 ring-inset ring-[hsl(var(--status-error)/0.35)]">
                {errorMsg()}
              </div>
            </Show>

            <Show when={view() === "settings"}>
              <div class="flex flex-col gap-4">
                <div class="flex flex-wrap items-center justify-between gap-2 border-b border-[hsl(var(--border-subtle))] pb-3">
                  <div>
                    <h1 class="text-lg font-semibold text-[hsl(var(--text-primary))]">Settings</h1>
                    <p class="text-xs text-[hsl(var(--text-muted))]">Neutral theme engine, revisitable changelog, and updates &amp; diagnostics.</p>
                  </div>
                  <Button size="sm" onClick={() => { setView("home"); void loadSurface(); }}>Back to Home</Button>
                </div>
                <div class="flex flex-wrap gap-1.5">
                  <Button size="sm" variant={settingsTab() === "theme" ? "default" : "outline"} onClick={() => setSettingsTab("theme")}>
                    Appearance
                  </Button>
                  <Button size="sm" variant={settingsTab() === "updates" ? "default" : "outline"} onClick={() => setSettingsTab("updates")}>
                    Updates &amp; Diagnostics
                  </Button>
                  <Button size="sm" variant={settingsTab() === "whats-new" ? "default" : "outline"} onClick={() => { setSettingsTab("whats-new"); markWhatsNewSeen(); }}>
                    What&apos;s new
                  </Button>
                </div>
                <Show when={settingsTab() === "theme"}><ThemePanel /></Show>
                <Show when={settingsTab() === "updates"}><UpdatesDiagnosticsBox /></Show>
                <Show when={settingsTab() === "whats-new"}><WhatsNewPanel onJumpSetting={handleJumpSetting} /></Show>
              </div>
            </Show>

            <Show when={view() !== "settings"}>
              <div class="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h1 class="text-lg font-semibold text-[hsl(var(--text-primary))]">
                    {view() === "home"
                      ? "Master Changelog Overview"
                      : view() === "entry"
                        ? "Changelog Entry"
                        : selectedTopic() || "All Updates"}
                  </h1>
                  <p class="text-xs text-[hsl(var(--text-muted))]">
                    {view() === "home"
                      ? "Analytics and latest unviewed updates rendered from A2UI v1.0 surfaces."
                      : `Lens: By ${lens()}${unviewedOnly() ? " · unviewed only" : ""}`}
                  </p>
                </div>
                <div class="flex items-center gap-2">
                  <Show when={view() === "topic" && selectedTopic()}>
                    <Button
                      size="sm"
                      onClick={async () => {
                        await apiRequest("POST", "/v1/topics/view", { path: selectedTopic() });
                        await refreshAll();
                        showToast(`Marked "${selectedTopic()}" viewed.`);
                      }}
                    >
                      Mark topic viewed
                    </Button>
                  </Show>
                  <Show when={view() === "entry"}>
                    <Button size="sm" onClick={() => { setView("home"); void loadSurface(); }}>Back</Button>
                  </Show>
                </div>
              </div>

              <Show
                when={!loading() && surface()}
                fallback={
                  <div class="rounded-lg bg-[hsl(var(--surface-1))] p-6 text-center text-xs text-[hsl(var(--text-muted))] ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
                    Loading A2UI surface…
                  </div>
                }
              >
                {(surf) => <A2UISurface messages={surf().messages} onAction={handleAction} />}
              </Show>
            </Show>
          </div>
        </main>

        {/* Live A2UI JSON Inspector */}
        <Show when={showInspector() && surface()}>
          <aside class="hidden w-96 shrink-0 flex-col border-l border-[hsl(var(--border-subtle))] bg-[hsl(var(--terminal))] xl:flex">
            <div class="flex items-center justify-between border-b border-[hsl(var(--border-subtle))] px-3 py-2 font-mono text-[11px] text-[hsl(var(--terminal-muted))]">
              <span>A2UI v1.0 Surface JSON</span>
              <button type="button" onClick={() => setShowInspector(false)} class="hover:text-[hsl(var(--terminal-foreground))]">
                Close
              </button>
            </div>
            <pre class="flex-1 overflow-auto p-3 font-mono text-[11px] leading-relaxed text-[hsl(var(--terminal-foreground))]">
              {JSON.stringify(surface(), null, 2)}
            </pre>
          </aside>
        </Show>
      </div>

      <Show when={toast()}>
        <div
          role="status"
          class="fixed bottom-4 right-4 z-50 rounded-md bg-[hsl(var(--surface-1))] px-3 py-2 text-xs text-[hsl(var(--text-primary))] ring-1 ring-inset ring-[hsl(var(--border-strong))]"
        >
          {toast()}
        </div>
      </Show>

      <Show when={showStores()}>
        <StoresModal
          stores={stores()}
          onClose={() => setShowStores(false)}
          onChanged={() => void refreshAll()}
        />
      </Show>

      <Show when={showFileModal()}>
        <FileEntryModal
          stores={stores()}
          onClose={() => setShowFileModal(false)}
          onFiled={(tp) => {
            setShowFileModal(false);
            setSelectedTopic(tp);
            setView("topic");
            void refreshAll();
            showToast(`Filed into ${tp}.`);
          }}
        />
      </Show>
    </div>
  );
}
