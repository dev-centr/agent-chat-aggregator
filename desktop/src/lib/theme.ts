import { createSignal } from "solid-js";
import { createThemeStore, type ThemeDocument, type ThemeEntry, type ThemeMode } from "@devcentr/theme-engine";

export const themeStore = createThemeStore({
  storageKey: "aca-theme-v2",
  defaultLightId: "day",
  defaultDarkId: "dusk",
});

const [tick, setTick] = createSignal(0);

export function initTheme(): () => void {
  themeStore.init();
  const unsub = themeStore.subscribe(() => setTick((t) => t + 1));
  return () => {
    unsub();
    themeStore.dispose();
  };
}

export function currentThemeMode(): ThemeMode {
  tick();
  return themeStore.theme();
}

export function toggleThemeMode(): void {
  themeStore.toggleTheme();
}

export function themeEntries(): ThemeEntry[] {
  tick();
  return themeStore.themeEntries();
}

export function lightThemeId(): string {
  tick();
  return themeStore.lightThemeId();
}

export function darkThemeId(): string {
  tick();
  return themeStore.darkThemeId();
}

export function selectTheme(id: string): boolean {
  return themeStore.selectTheme(id);
}

export function importThemeText(text: string): string[] {
  return themeStore.importThemeText(text);
}

export function exportThemeDoc(id: string): ThemeDocument {
  return themeStore.documentFor(id);
}

export function resetTheme(id: string): void {
  themeStore.resetTheme(id);
}
