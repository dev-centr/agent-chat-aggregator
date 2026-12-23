import { For, Show } from "solid-js";
import releasesData from "~/data/releases.json";
import { openExternalUrl } from "~/lib/api";
import { Button } from "~/components/ui/button";

export const CURRENT_VERSION = "0.1.1";
const SEEN_KEY = "aca-last-seen-changelog-version";
const AUTO_SHOW_KEY = "aca-show-whats-new-after-update";

export function shouldAutoShowWhatsNew(): boolean {
  try {
    if (localStorage.getItem(AUTO_SHOW_KEY) === "false") return false;
    const seen = localStorage.getItem(SEEN_KEY);
    if (!seen) {
      // Fresh install: initialize silently so onboarding is never interrupted.
      localStorage.setItem(SEEN_KEY, CURRENT_VERSION);
      return false;
    }
    return seen !== CURRENT_VERSION;
  } catch {
    return false;
  }
}

export function markWhatsNewSeen(): void {
  try {
    localStorage.setItem(SEEN_KEY, CURRENT_VERSION);
  } catch {
    /* ignore */
  }
}

export function isAutoShowWhatsNewEnabled(): boolean {
  try {
    return localStorage.getItem(AUTO_SHOW_KEY) !== "false";
  } catch {
    return true;
  }
}

export function setAutoShowWhatsNewEnabled(val: boolean): void {
  try {
    localStorage.setItem(AUTO_SHOW_KEY, val ? "true" : "false");
  } catch {
    /* ignore */
  }
}

function glyph(name: string): string {
  switch (name) {
    case "layers": return "▤";
    case "database": return "⛁";
    case "sparkles": return "◇";
    case "palette": return "◐";
    case "shield": return "◈";
    default: return "•";
  }
}

export function WhatsNewPanel(props: { onJumpSetting: (targetId: string) => void }) {
  const latest = releasesData.releases[0];
  return (
    <div class="flex flex-col gap-4">
      <div class="rounded-lg bg-[hsl(var(--surface-2))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
        <div class="mb-1 flex items-center gap-2 font-mono text-[11px] text-[hsl(var(--text-muted))]">
          <span>{releasesData.app}</span>
          <span>v{latest.version}</span>
        </div>
        <h3 class="text-lg font-semibold text-[hsl(var(--text-primary))]">
          What&apos;s new in {latest.version}
        </h3>
        <p class="mt-1 text-sm text-[hsl(var(--text-muted))]">{latest.summary}</p>
      </div>

      <div class="flex flex-col gap-2.5">
        <For each={latest.items}>
          {(item) => (
            <div class="flex items-start gap-3 rounded-lg bg-[hsl(var(--surface-1))] p-3.5 ring-1 ring-inset ring-[hsl(var(--border-subtle))]">
              <div class="flex h-9 w-9 shrink-0 items-center justify-center rounded-md bg-[hsl(var(--surface-2))] text-sm text-[hsl(var(--text-primary))]">
                {glyph(item.icon)}
              </div>
              <div class="min-w-0 flex-1">
                <h4 class="text-sm font-semibold text-[hsl(var(--text-primary))]">{item.title}</h4>
                <p class="mt-0.5 text-xs leading-relaxed text-[hsl(var(--text-muted))]">{item.body}</p>
                <Show when={item.settingTarget}>
                  {(target) => (
                    <div class="mt-2">
                      <Button size="sm" variant="outline" onClick={() => props.onJumpSetting(target())}>
                        {item.actionLabel ?? "Open this setting"}
                      </Button>
                    </div>
                  )}
                </Show>
              </div>
            </div>
          )}
        </For>
      </div>

      <div class="flex items-center justify-between border-t border-[hsl(var(--border-subtle))] pt-3">
        <label class="inline-flex cursor-pointer items-center gap-2 text-xs text-[hsl(var(--text-muted))]">
          <input
            type="checkbox"
            checked={isAutoShowWhatsNewEnabled()}
            onChange={(e) => setAutoShowWhatsNewEnabled(e.currentTarget.checked)}
            class="h-4 w-4 accent-[hsl(var(--copper))]"
          />
          Show What&apos;s new after updates
        </label>
        <button
          type="button"
          onClick={() => openExternalUrl(latest.fullNotesUrl)}
          class="text-xs font-medium text-[hsl(var(--link))] underline underline-offset-4 hover:text-[hsl(var(--link-hover))]"
        >
          Read the full release notes on {latest.fullNotesHost}
        </button>
      </div>
    </div>
  );
}
