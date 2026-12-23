import { createSignal, For, Show } from "solid-js";
import {
  darkThemeId,
  exportThemeDoc,
  importThemeText,
  lightThemeId,
  resetTheme,
  selectTheme,
  themeEntries,
} from "~/lib/theme";
import { Button } from "~/components/ui/button";

export function ThemePanel() {
  const [status, setStatus] = createSignal("");
  const [importText, setImportText] = createSignal("");

  const lightPresets = () => themeEntries().filter((e) => e.scheme === "light");
  const darkPresets = () => themeEntries().filter((e) => e.scheme === "dark");

  const handleExport = (id: string) => {
    const json = JSON.stringify(exportThemeDoc(id), null, 2);
    navigator.clipboard?.writeText(json).catch(() => {});
    setStatus(`Copied theme JSON for "${id}" to clipboard.`);
  };

  const handleImport = () => {
    try {
      const ids = importThemeText(importText());
      setStatus(`Imported ${ids.join(", ")}.`);
      setImportText("");
    } catch (e) {
      setStatus(e instanceof Error ? e.message : "Could not import theme.");
    }
  };

  return (
    <div id="settings-theme" class="flex flex-col gap-4">
      <div>
        <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">Light mode theme</h3>
        <p class="text-xs text-[hsl(var(--text-muted))]">Default is neutral Day. Changes apply live via @devcentr/theme-engine.</p>
        <div class="mt-2 grid grid-cols-1 gap-2 sm:grid-cols-2">
          <For each={lightPresets()}>
            {(entry) => (
              <button
                type="button"
                onClick={() => selectTheme(entry.id)}
                class={`flex flex-col gap-0.5 rounded-lg p-3 text-left ring-1 ring-inset transition-colors ${
                  lightThemeId() === entry.id
                    ? "bg-[hsl(var(--surface-2))] ring-[hsl(var(--border-strong))]"
                    : "bg-[hsl(var(--surface-1))] ring-[hsl(var(--border-subtle))] hover:bg-[hsl(var(--surface-2))]"
                }`}
              >
                <div class="flex items-center justify-between gap-2">
                  <span class="text-xs font-semibold text-[hsl(var(--text-primary))]">{entry.name}</span>
                  <Show when={entry.id === "day"}>
                    <span class="font-mono text-[10px] text-[hsl(var(--text-muted))]">default</span>
                  </Show>
                </div>
                <span class="text-[11px] text-[hsl(var(--text-muted))]">{entry.blurb}</span>
              </button>
            )}
          </For>
        </div>
      </div>

      <div>
        <h3 class="text-sm font-semibold text-[hsl(var(--text-primary))]">Dark mode theme</h3>
        <p class="text-xs text-[hsl(var(--text-muted))]">Default is neutral Dusk. Changing the OS theme clears manual light/dark override.</p>
        <div class="mt-2 grid grid-cols-1 gap-2 sm:grid-cols-2">
          <For each={darkPresets()}>
            {(entry) => (
              <button
                type="button"
                onClick={() => selectTheme(entry.id)}
                class={`flex flex-col gap-0.5 rounded-lg p-3 text-left ring-1 ring-inset transition-colors ${
                  darkThemeId() === entry.id
                    ? "bg-[hsl(var(--surface-2))] ring-[hsl(var(--border-strong))]"
                    : "bg-[hsl(var(--surface-1))] ring-[hsl(var(--border-subtle))] hover:bg-[hsl(var(--surface-2))]"
                }`}
              >
                <div class="flex items-center justify-between gap-2">
                  <span class="text-xs font-semibold text-[hsl(var(--text-primary))]">{entry.name}</span>
                  <Show when={entry.id === "dusk"}>
                    <span class="font-mono text-[10px] text-[hsl(var(--text-muted))]">default</span>
                  </Show>
                </div>
                <span class="text-[11px] text-[hsl(var(--text-muted))]">{entry.blurb}</span>
              </button>
            )}
          </For>
        </div>
      </div>

      <div class="flex flex-wrap gap-2">
        <Button size="sm" onClick={() => handleExport(lightThemeId())}>Copy light theme JSON</Button>
        <Button size="sm" onClick={() => handleExport(darkThemeId())}>Copy dark theme JSON</Button>
        <Button size="sm" variant="ghost" onClick={() => { resetTheme("day"); resetTheme("dusk"); selectTheme("day"); selectTheme("dusk"); setStatus("Reset to neutral Day / Dusk."); }}>
          Reset defaults
        </Button>
      </div>

      <div class="flex flex-col gap-2 rounded-lg bg-[hsl(var(--surface-1))] p-3 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
        <label class="text-xs font-medium text-[hsl(var(--text-muted))]">Import theme document (JSON / JSON5)</label>
        <textarea
          rows={3}
          value={importText()}
          onInput={(e) => setImportText(e.currentTarget.value)}
          placeholder='{"themeEngine": 1, "name": "Custom", "scheme": "dark", ...}'
          class="rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-0))] p-2 font-mono text-xs text-[hsl(var(--text-primary))]"
        />
        <div>
          <Button size="sm" variant="default" onClick={handleImport}>Import theme</Button>
        </div>
      </div>

      <Show when={status()}>
        <p role="status" class="text-xs text-[hsl(var(--text-muted))]">{status()}</p>
      </Show>
    </div>
  );
}
