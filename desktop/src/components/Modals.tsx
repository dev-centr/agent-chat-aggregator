import { createSignal, For, Show } from "solid-js";
import { apiRequest, type StoreConfig } from "~/lib/api";
import { Button } from "~/components/ui/button";
import { Badge } from "~/components/ui/badge";
import { Input } from "~/components/ui/primitives";

export function StoresModal(props: {
  stores: StoreConfig[];
  onClose: () => void;
  onChanged: () => void;
}) {
  const [id, setId] = createSignal("");
  const [label, setLabel] = createSignal("");
  const [level, setLevel] = createSignal<"personal" | "org" | "team" | "domain">("org");
  const [backend, setBackend] = createSignal<"local" | "folder" | "gdrive" | "http">("folder");
  const [path, setPath] = createSignal("");
  const [url, setUrl] = createSignal("");
  const [folderId, setFolderId] = createSignal("");
  const [tokenEnv, setTokenEnv] = createSignal("ACA_GDRIVE_TOKEN");
  const [msg, setMsg] = createSignal("");

  const addStore = async () => {
    if (!id().trim()) {
      setMsg("Store ID is required.");
      return;
    }
    try {
      await apiRequest("POST", "/v1/stores", {
        id: id().trim(),
        label: label().trim() || id().trim(),
        level: level(),
        backend: backend(),
        path: path().trim(),
        url: url().trim(),
        folderId: folderId().trim(),
        tokenEnv: tokenEnv().trim(),
        subscribed: true,
      });
      setId("");
      setLabel("");
      setPath("");
      setUrl("");
      setFolderId("");
      setMsg("Store saved.");
      props.onChanged();
    } catch (e) {
      setMsg(e instanceof Error ? e.message : "Failed to save store.");
    }
  };

  return (
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4"
      onClick={(e) => {
        if (e.target === e.currentTarget) props.onClose();
      }}
    >
      <div class="max-h-[88vh] w-full max-w-2xl overflow-auto rounded-lg border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] p-5">
        <div class="mb-4 flex items-center justify-between">
          <div>
            <h2 class="text-base font-semibold text-[hsl(var(--text-primary))]">Subscribed Stores</h2>
            <p class="text-xs text-[hsl(var(--text-muted))]">
              Combine personal, org, team, and cloud stores. Duplicate entries merge automatically by SHA-256 hash.
            </p>
          </div>
          <Button size="sm" variant="ghost" onClick={props.onClose}>Close</Button>
        </div>

        <div class="mb-5 flex flex-col gap-2">
          <For each={props.stores}>
            {(s) => (
              <div class="flex flex-wrap items-center justify-between gap-2 rounded-md bg-[hsl(var(--surface-0))] p-3 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
                <div class="min-w-0">
                  <div class="flex items-center gap-2">
                    <span class="text-xs font-semibold text-[hsl(var(--text-primary))]">{s.label}</span>
                    <Badge>{s.level}</Badge>
                    <Badge tone="positive">{s.backend}</Badge>
                  </div>
                  <div class="mt-0.5 truncate font-mono text-[11px] text-[hsl(var(--text-muted))]">
                    id={s.id}{s.path ? ` · ${s.path}` : ""}{s.url ? ` · ${s.url}` : ""}{s.folderId ? ` · gdrive:${s.folderId}` : ""}
                  </div>
                </div>
                <div class="flex items-center gap-2">
                  <Button
                    size="sm"
                    onClick={async () => {
                      await apiRequest("POST", "/v1/stores/subscribe", { id: s.id, subscribed: !s.subscribed });
                      props.onChanged();
                    }}
                  >
                    {s.subscribed ? "Subscribed" : "Subscribe"}
                  </Button>
                  <Show when={s.id !== "personal"}>
                    <Button
                      size="sm"
                      variant="ghost"
                      onClick={async () => {
                        if (!window.confirm(`Remove store "${s.id}"?`)) return;
                        await apiRequest("POST", "/v1/stores/remove", { id: s.id });
                        props.onChanged();
                      }}
                    >
                      Remove
                    </Button>
                  </Show>
                </div>
              </div>
            )}
          </For>
        </div>

        <div class="flex flex-col gap-3 border-t border-[hsl(var(--border-subtle))] pt-4">
          <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">Add store</h3>
          <div class="grid gap-2 sm:grid-cols-2">
            <Input placeholder="Store ID (e.g. dev-centr-org)" value={id()} onInput={(e) => setId(e.currentTarget.value)} />
            <Input placeholder="Label (e.g. DevCentr Org)" value={label()} onInput={(e) => setLabel(e.currentTarget.value)} />
            <select
              value={level()}
              onChange={(e) => setLevel(e.currentTarget.value as "personal" | "org" | "team" | "domain")}
              class="h-8 rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-2 text-xs text-[hsl(var(--text-primary))]"
            >
              <option value="personal">personal</option>
              <option value="org">org</option>
              <option value="team">team</option>
              <option value="domain">domain</option>
            </select>
            <select
              value={backend()}
              onChange={(e) => setBackend(e.currentTarget.value as "local" | "folder" | "gdrive" | "http")}
              class="h-8 rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-2 text-xs text-[hsl(var(--text-primary))]"
            >
              <option value="folder">folder (Google Drive / OneDrive / Syncthing)</option>
              <option value="gdrive">gdrive (Google Drive REST API v3)</option>
              <option value="http">http (Cloud serve instance)</option>
              <option value="local">local</option>
            </select>
          </div>
          <Show when={backend() === "folder"}>
            <Input placeholder="Synced folder path (e.g. G:\My Drive\AgentChangelog)" value={path()} onInput={(e) => setPath(e.currentTarget.value)} />
          </Show>
          <Show when={backend() === "http"}>
            <div class="grid gap-2 sm:grid-cols-2">
              <Input placeholder="https://changelog.example.com" value={url()} onInput={(e) => setUrl(e.currentTarget.value)} />
              <Input placeholder="Token env var name (e.g. ACA_AUTH_TOKEN)" value={tokenEnv()} onInput={(e) => setTokenEnv(e.currentTarget.value)} />
            </div>
          </Show>
          <Show when={backend() === "gdrive"}>
            <div class="grid gap-2 sm:grid-cols-2">
              <Input placeholder="Folder ID or appDataFolder" value={folderId()} onInput={(e) => setFolderId(e.currentTarget.value)} />
              <Input placeholder="Token env var name (ACA_GDRIVE_TOKEN)" value={tokenEnv()} onInput={(e) => setTokenEnv(e.currentTarget.value)} />
            </div>
          </Show>
          <div class="flex items-center justify-between">
            <span class="text-xs text-[hsl(var(--text-muted))]">Only env-var names are stored in stores.kdl — never secrets.</span>
            <Button variant="default" onClick={addStore}>Save store</Button>
          </div>
          <Show when={msg()}>
            <p role="status" class="text-xs text-[hsl(var(--text-muted))]">{msg()}</p>
          </Show>
        </div>
      </div>
    </div>
  );
}

export function FileEntryModal(props: {
  stores: StoreConfig[];
  onClose: () => void;
  onFiled: (topicPath: string) => void;
}) {
  const [topic, setTopic] = createSignal("dev-centr/_workspace/general");
  const [alsoIn, setAlsoIn] = createSignal("");
  const [title, setTitle] = createSignal("");
  const [summary, setSummary] = createSignal("");
  const [body, setBody] = createSignal("");
  const [harness, setHarness] = createSignal("antigravity");
  const [storeId, setStoreId] = createSignal(props.stores[0]?.id ?? "personal");
  const [a2uiJson, setA2uiJson] = createSignal("");
  const [err, setErr] = createSignal("");

  const submit = async () => {
    if (!title().trim() || !topic().trim()) {
      setErr("Topic and title are required.");
      return;
    }
    try {
      const payload: Record<string, unknown> = {
        primaryTopic: topic().trim(),
        alsoIn: alsoIn().split(",").map((s) => s.trim()).filter(Boolean),
        title: title().trim(),
        summary: summary().trim(),
        bodyMarkdown: body(),
        harness: harness().trim(),
        storeId: storeId(),
      };
      if (a2uiJson().trim()) {
        payload.nestedSurface = JSON.parse(a2uiJson());
      }
      const res = await apiRequest<{ primaryTopic: string }>("POST", "/v1/entries", payload);
      props.onFiled(res.primaryTopic);
    } catch (e) {
      setErr(e instanceof Error ? e.message : "Failed to file entry.");
    }
  };

  return (
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4"
      onClick={(e) => {
        if (e.target === e.currentTarget) props.onClose();
      }}
    >
      <div class="max-h-[88vh] w-full max-w-xl overflow-auto rounded-lg border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] p-5">
        <div class="mb-4 flex items-center justify-between">
          <h2 class="text-base font-semibold text-[hsl(var(--text-primary))]">File Changelog Update</h2>
          <Button size="sm" variant="ghost" onClick={props.onClose}>Close</Button>
        </div>

        <div class="flex flex-col gap-3">
          <div class="grid gap-2 sm:grid-cols-2">
            <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
              Primary topic (&lt;scope&gt;/&lt;project&gt;/&lt;topic&gt;)
              <Input value={topic()} onInput={(e) => setTopic(e.currentTarget.value)} />
            </label>
            <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
              Store
              <select
                value={storeId()}
                onChange={(e) => setStoreId(e.currentTarget.value)}
                class="h-8 rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-2 text-xs text-[hsl(var(--text-primary))]"
              >
                <For each={props.stores}>{(s) => <option value={s.id}>{s.label}</option>}</For>
              </select>
            </label>
          </div>
          <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
            Secondary links (comma-separated, e.g. dlang-supplemental/dui)
            <Input value={alsoIn()} onInput={(e) => setAlsoIn(e.currentTarget.value)} />
          </label>
          <div class="grid gap-2 sm:grid-cols-2">
            <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
              Title
              <Input value={title()} onInput={(e) => setTitle(e.currentTarget.value)} placeholder="Short descriptive headline" />
            </label>
            <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
              Harness
              <Input value={harness()} onInput={(e) => setHarness(e.currentTarget.value)} />
            </label>
          </div>
          <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
            Summary
            <Input value={summary()} onInput={(e) => setSummary(e.currentTarget.value)} />
          </label>
          <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
            Details (Markdown)
            <textarea
              rows={4}
              value={body()}
              onInput={(e) => setBody(e.currentTarget.value)}
              class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-0))] p-2 text-sm text-[hsl(var(--text-primary))]"
            />
          </label>
          <label class="flex flex-col gap-1 text-xs text-[hsl(var(--text-muted))]">
            Optional nested A2UI v1.0 JSON surface
            <textarea
              rows={2}
              value={a2uiJson()}
              onInput={(e) => setA2uiJson(e.currentTarget.value)}
              placeholder='[{"version":"1.0","createSurface":{...}}]'
              class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-0))] p-2 font-mono text-xs text-[hsl(var(--text-primary))]"
            />
          </label>
          <Show when={err()}>
            <p role="status" class="text-xs text-[hsl(var(--status-error))]">{err()}</p>
          </Show>
          <div class="flex justify-end gap-2">
            <Button onClick={props.onClose}>Cancel</Button>
            <Button variant="default" onClick={submit}>File entry</Button>
          </div>
        </div>
      </div>
    </div>
  );
}
