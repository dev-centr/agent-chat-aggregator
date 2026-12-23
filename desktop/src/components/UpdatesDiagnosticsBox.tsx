import { onSettled, Show } from "solid-js";
import { isTauri, openExternalUrl } from "~/lib/api";
import { CURRENT_VERSION } from "~/components/WhatsNewPanel";

export function UpdatesDiagnosticsBox() {
  let hostEl: HTMLDivElement | undefined;

  onSettled(() => {
    if (!isTauri() || !hostEl) return;
    let dispose: (() => void) | undefined;
    let cancelled = false;
    void (async () => {
      try {
        const { invoke } = await import("@tauri-apps/api/core");
        const { createTauriAppEssentialsClient } = await import("@devcentr/app-essentials/tauri");
        const { mountUpdatesDiagnosticsPanel } = await import("@devcentr/configui-web/dom");
        if (cancelled || !hostEl) return;
        const bridge = createTauriAppEssentialsClient(invoke);
        dispose = mountUpdatesDiagnosticsPanel(hostEl, {
          bridge,
          onOpenExternal: (url: string) => {
            void openExternalUrl(url);
          },
        });
      } catch {
        /* fallback rendered below */
      }
    })();
    return () => {
      cancelled = true;
      dispose?.();
    };
  });

  return (
    <div id="settings-updates" class="flex flex-col gap-3">
      <Show
        when={isTauri()}
        fallback={
          <div class="grid gap-3 md:grid-cols-3">
            <div class="dc-ud-card">
              <h4 class="text-sm font-semibold">Version &amp; Updates</h4>
              <p class="mt-1 font-mono text-xs text-[hsl(var(--text-muted))]">v{CURRENT_VERSION} (web / cloud host)</p>
              <p class="mt-2 text-xs text-[hsl(var(--text-muted))]">Update the container or binary on the host server.</p>
            </div>
            <div class="dc-ud-card">
              <h4 class="text-sm font-semibold">Debug Information</h4>
              <p class="mt-1 text-xs text-[hsl(var(--text-muted))]">Hosted via agent-chat-aggregator serve.</p>
            </div>
            <div class="dc-ud-card">
              <h4 class="text-sm font-semibold">Application Logs</h4>
              <p class="mt-1 text-xs text-[hsl(var(--text-muted))]">Inspect server stderr logs on the host machine.</p>
            </div>
          </div>
        }
      >
        <div ref={hostEl} />
      </Show>
    </div>
  );
}
