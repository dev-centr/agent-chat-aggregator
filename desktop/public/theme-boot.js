// Pre-paint neutral theme boot script (prevents FOUC; matches Day/Dusk defaults in src/lib/theme.ts).
(function () {
  try {
    var raw = localStorage.getItem("aca-theme-v2");
    var parsed = raw ? JSON.parse(raw) : null;
    var sysDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
    var sysMode = sysDark ? "dark" : "light";
    var mode = sysMode;
    if (parsed && parsed.mode && parsed.mode.system === sysMode && (parsed.mode.theme === "dark" || parsed.mode.theme === "light")) {
      mode = parsed.mode.theme;
    }
    var root = document.documentElement;
    if (mode === "dark") root.classList.add("dark");
    else root.classList.remove("dark");
    root.style.colorScheme = mode;
    var vars = parsed && parsed.applied && parsed.applied[mode];
    if (vars && typeof vars === "object") {
      Object.keys(vars).forEach(function (k) {
        root.style.setProperty(k, vars[k]);
      });
    }
  } catch (e) {
    /* keep CSS Day/Dusk fallbacks */
  }
})();
