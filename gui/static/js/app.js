// app.js — shell, routing, rendering and event wiring.
import { html, raw, when, $ } from "./dom.js";
import { icon, sq, spinner, status as stIcon } from "./icons.js";
import { appIcon } from "./art.js";
import { S, actions, update, setRenderer, applyPrefs, navigate, refreshStatus, openMenu, closeMenu, closeSheet, setTheme, jobRunning, persist } from "./core.js";
import { renderSheet, renderMenu, renderHud, onInput as sheetInput } from "./sheets.js";
import { macInfo } from "./macs.js";
import { api } from "./api.js";
import * as overview from "./views/overview.js";
import * as bootrom from "./views/bootrom.js";
import * as rebuild from "./views/rebuild.js";
import * as gpu from "./views/gpu.js";
import * as backups from "./views/backups.js";
import * as library from "./views/library.js";
import * as advanced from "./views/advanced.js";
import * as activity from "./views/activity.js";

const VIEWS = { overview, bootrom, rebuild, gpu, backups, library, advanced, activity };

// ------------------------------------------------------------------ sidebar --
function navItem(route, ic, color, label, { meta = "", locked = false } = {}) {
  const on = S.route === route;
  return html`<button id="nav-${route}" class="nav-item ${on ? "active" : ""} ${locked ? "locked" : ""}" data-act="go" data-to="${route}" aria-current="${on ? "page" : "false"}">
    ${sq(ic, locked ? "gray" : color)}<span class="nav-label">${label}</span>
    ${when(locked, () => html`<span class="nav-meta">${icon("lock")}</span>`, () => when(meta, () => html`<span class="nav-meta">${meta}</span>`))}
  </button>`;
}

function sidebar() {
  const st = S.status; const m = st.machine; const ex = st.expert;
  const info = macInfo(m.model);
  const running = jobRunning();
  return html`
    <div class="brand">${appIcon()}<div><div class="name">GopForge Live</div><div class="sub">Boot Screen Utility</div></div></div>
    <div class="nav-section"><div class="nav-title">This Mac</div>
      ${navItem("overview", /^iMac/.test(m.model) ? "imac" : "macpro", "graphite", info.name, { meta: m.model })}
    </div>
    <div class="nav-section"><div class="nav-title">Boot Screen</div>
      ${navItem("bootrom", "chip", "orange", "Add GOP cMP", { locked: !(m.allow_bootrom || ex) })}
      ${navItem("rebuild", "download", "teal", "4,1→5,1 Crossflash", { locked: !(m.allow_bootrom || ex) })}
      ${navItem("gpu", "gpu", "purple", "Graphics Card", { locked: !(m.allow_gpu || ex || m.class === "cmp-bootrom") })}
    </div>
    <div class="nav-section"><div class="nav-title">Library</div>
      ${navItem("backups", "archive", "blue", "Backups", { meta: S.backups?.files ? String(S.backups.files.filter((f) => !["stripped", "built"].includes(f.kind)).length) : "" })}
      ${navItem("library", "layers", "indigo", "ROM Library", { meta: String(st.library.roms) })}
      ${navItem("activity", "terminal", "graphite", "Activity", { meta: running ? spinner() : "" })}
    </div>
    <div class="nav-section"><div class="nav-title">Firmware Builders</div>
      ${navItem("advanced", "wrench", "red", "Advanced")}
    </div>
    <div class="sidebar-foot">
      ${st.storage.kind === "usb"
        ? html`<div class="storage-chip"><span class="dot green"></span><span>Saving backups to the USB</span></div>`
        : html`<button class="storage-chip link" data-act="sheet" data-sheet="storage" title="Where backups and the log are kept">
            <span class="dot ${st.storage.kind === "drive" ? "green" : "orange"}"></span>
            <span>${st.storage.kind === "drive" ? `Saving to “${st.storage.drive?.label || st.storage.drive?.dev}”` : "Memory only — Save to USB…"}</span></button>`}
      ${when(ex, () => html`<div class="storage-chip"><span class="dot orange"></span><span>Expert Mode on</span></div>`)}
      <div class="foot-row"><span class="t-caption faint">v${st.version}</span>
        <span><button class="btn icon" data-act="sheet" data-sheet="settings" title="Settings">${icon("sliders")}</button></span></div>
    </div>`;
}

// ------------------------------------------------------------------ toolbar --
function toolbar() {
  const v = VIEWS[S.route];
  const j = S.job;
  return html`
    <div><div class="tb-title">${v.title}</div></div>
    <div class="spacer"></div>
    ${when(j && j.state === "running" && !j.hud, () => html`<span class="pill">${spinner()} ${j.title}</span>`)}
    ${when(S.status.mock, () => html`<span class="pill purple">${icon("sparkle")} Demo</span>`)}
    <button class="btn icon" data-act="toggle-theme" title="Appearance">${icon(S.theme === "dark" ? "sun" : "moon")}</button>
    <button class="btn icon" data-act="sheet" data-sheet="settings" title="Settings">${icon("sliders")}</button>
    <button class="btn icon" data-act="power-menu" title="Power">${icon("power")}</button>`;
}

function toasts() {
  return html`${S.toasts.map((t) => html`<div class="toast" id="toast-${t.id}" role="status">
    ${stIcon(t.level)}<div><div class="t-title">${t.title}</div>${when(t.body, () => html`<div class="t-body">${t.body}</div>`)}</div></div>`)}`;
}

function splash(err) {
  return html`<div class="wallpaper"></div><div class="splash"><div>
    ${appIcon()}
    <div class="title">GopForge Live</div>
    <div class="sub">${err || "Getting to know this Mac…"}</div>
    ${err ? html`<div class="btn-row" style="justify-content:center"><button class="btn primary" data-act="retry">Try Again</button></div>`
          : html`<div class="progress indeterminate"><i></i></div>`}
  </div></div>`;
}

// ------------------------------------------------------------------- render --
const last = {};
function patch(id, content) {
  const s = String(content);
  if (last[id] === s) return false;
  const el = document.getElementById(id);
  if (!el) return false;
  el.innerHTML = s; last[id] = s;
  return true;
}

function render() {
  const root = document.getElementById("root");
  if (S.booting || !S.status) {
    const s = String(splash(S.error));
    if (last.root !== s) { root.innerHTML = s; last.root = s; }
    return;
  }
  if (!document.getElementById("page")) {
    root.innerHTML = `<div class="wallpaper"></div>
      <div class="app"><aside class="sidebar" id="sidebar" aria-label="Sidebar"></aside>
      <div class="main"><header class="toolbar" id="toolbar"></header>
      <div class="scroller" id="scroller"><main id="page"></main></div></div></div>
      <div id="overlay"></div><div id="hud"></div><div class="toasts" id="toasts" aria-live="polite"></div>`;
    for (const k of Object.keys(last)) delete last[k];
  }
  // keep focus + caret across re-renders
  const a = document.activeElement;
  const keep = a && a.id ? { id: a.id, s: a.selectionStart, e: a.selectionEnd } : null;
  const modal = !!(S.menu || S.sheet);
  if (modal && !wasModal) opener = a?.dataset?.act ? focusKey(a) : null;
  const keepKey = a && !a.id && a.dataset?.act ? focusKey(a) : null;

  patch("sidebar", sidebar());
  patch("toolbar", toolbar());
  patch("page", VIEWS[S.route].render());
  patch("overlay", html`${renderSheet()}${renderMenu()}`);
  patch("hud", renderHud());
  patch("toasts", toasts());
  persist();

  if (keep) {
    const el = document.getElementById(keep.id);
    if (el && el !== document.activeElement) {
      el.focus();
      try { if (keep.s != null) el.setSelectionRange(keep.s, keep.e); } catch { /* not a text field */ }
    }
  }
  if (keepKey && !document.contains(a)) {     // a control without an id: find its replacement
    [...document.querySelectorAll("[data-act]")].find((el) => focusKey(el) === keepKey)?.focus();
  }
  if (!modal && wasModal) restoreFocus();
  wasModal = modal;
  // a freshly opened menu takes the focus, so it works without a mouse
  if (S.menu && !S.menu._focused) { document.querySelector(".menu button")?.focus(); S.menu._focused = true; }
  // autofocus fields inside a freshly opened sheet
  if (S.sheet && !S.sheet._focused) {
    const f = document.querySelector("#overlay .field") || document.querySelector("#overlay .btn.primary, #overlay .btn.destructive");
    if (f) { f.focus(); S.sheet._focused = true; }
  }
}
setRenderer(render);

// ----------------------------------------------------------- keyboard focus --
// The app must be fully usable without a mouse (Bluetooth ones don't work here), and
// Tab must never leave the page: beyond its ends lies Firefox's hidden toolbar.
const focusKey = (el) => JSON.stringify(el.dataset);
const focusScope = () => document.querySelector(".menu") || document.querySelector(".scrim") || document;
const focusables = (scope) => [...scope.querySelectorAll('button, input, a[href], [tabindex="0"]')]
  .filter((el) => !el.disabled && el.getClientRects().length);

let wasModal = false;
let opener = null;                 // what had the focus before a menu or sheet opened
function restoreFocus() {
  if (opener && document.activeElement === document.body)
    [...document.querySelectorAll("[data-act]")].find((el) => focusKey(el) === opener)?.focus();
  opener = null;
}
function moveFocus(step) {
  const scope = focusScope(); const list = focusables(scope);
  if (!list.length) return;
  const at = list.indexOf(document.activeElement);
  const next = at < 0 ? (step > 0 ? 0 : list.length - 1) : (at + step + list.length) % list.length;
  list[next].focus();
}

// ------------------------------------------------------------------- routing --
async function route() {
  const r = (location.hash.replace(/^#\/?/, "") || "overview").split("?")[0];
  const next = VIEWS[r] ? r : "overview";
  const changed = next !== S.route;
  S.route = next; closeMenu();
  update();
  if (changed) { const sc = document.getElementById("scroller"); if (sc) sc.scrollTop = 0; }
  await VIEWS[next].enter?.();
}
window.addEventListener("hashchange", route);

// ------------------------------------------------------------------- events --
Object.assign(actions, {
  go: (el, e) => { e.preventDefault?.(); navigate(el.dataset.to); },
  "toggle-console": (el) => { const id = el.dataset.id; S.ui.console[id] = !S.ui.console[id]; update(); },
  "toggle-theme": () => setTheme(S.theme === "dark" ? "light" : "dark"),
  "power-menu": (el) => (S.menu ? closeMenu() : openMenu("power", el)),
  retry: () => boot(),
});

document.addEventListener("click", (e) => {
  const el = e.target.closest("[data-act]");
  if (S.menu && !e.target.closest(".menu") && !(el && el.dataset.act === "power-menu")) closeMenu();
  if (!el) return;
  const fn = actions[el.dataset.act];
  if (fn) { if (el.tagName === "A") e.preventDefault(); fn(el, e); }
});

document.addEventListener("input", (e) => {
  const el = e.target;
  if (!el.dataset || !el.dataset.input) return;
  if (sheetInput(el)) return;
  if (library.onInput(el) || advanced.onInput(el)) return;
});

document.addEventListener("keydown", (e) => {
  if (e.key === "Tab" && !e.ctrlKey && !e.altKey && !e.metaKey) { e.preventDefault(); moveFocus(e.shiftKey ? -1 : 1); return; }
  if (S.menu && (e.key === "ArrowDown" || e.key === "ArrowUp")) { e.preventDefault(); moveFocus(e.key === "ArrowUp" ? -1 : 1); return; }
  if (e.key === "Escape") {
    if (S.menu) { closeMenu(); return; }
    if (S.sheet && !(S.job && S.job.hud && S.job.state === "running")) { closeSheet(); return; }
  }
  // One press, one action: a held key must not run through a menu and its dialog, and
  // the press that closes a dialog must not also click the button that gets the focus back.
  if ((e.key === "Enter" || e.key === " ") && e.repeat && !e.target.matches?.("input")) { e.preventDefault(); return; }
  if (e.key === "Enter" && e.target.id === "confirm-field") { e.preventDefault(); actions["confirm-go"]?.(); return; }
  if (e.key === "Enter" && e.target.id === "expert-field") { e.preventDefault(); actions["expert-on"]?.(); return; }
  // keyboard activation for role=button / radio rows
  if ((e.key === "Enter" || e.key === " ") && e.target.matches?.('[tabindex="0"][data-act]')) {
    e.preventDefault(); e.target.click();
  }
});

// Block accidental navigation away (the kiosk has no chrome, but just in case).
window.addEventListener("beforeunload", (e) => { if (jobRunning()) { e.preventDefault(); e.returnValue = ""; } });

// ------------------------------------------------------------------- display --
// The kiosk has no window manager; session.sh sizes the window to the screen. If
// that ever goes wrong and the window is larger than the screen, pin the app to the
// visible screen area so nothing ends up past the edge.
function fitToScreen() {
  const sw = screen.width, sh = screen.height;
  const over = innerWidth > sw + 2 || innerHeight > sh + 2;
  const root = document.documentElement;
  if (over) {
    root.style.setProperty("--app-w", `${sw}px`);
    root.style.setProperty("--app-h", `${sh}px`);
    document.body.dataset.fit = "1";
  } else {
    root.style.removeProperty("--app-w"); root.style.removeProperty("--app-h");
    delete document.body.dataset.fit;
  }
  return over;
}
window.addEventListener("resize", fitToScreen);

// Log the real viewport once per session (shows up in the USB log).
function reportDisplay() {
  api.post("/api/client", { vw: innerWidth, vh: innerHeight, sw: screen.width, sh: screen.height, dpr: devicePixelRatio });
}

// --------------------------------------------------------------------- boot --
async function boot() {
  fitToScreen();
  applyPrefs();
  S.booting = true; S.error = null; update();
  const t0 = Date.now();
  let s;
  for (let i = 0; i < 40; i++) {           // the backend may still be starting
    s = await refreshStatus();
    if (s.ok) break;
    await new Promise((r) => setTimeout(r, 500));
  }
  await new Promise((r) => setTimeout(r, Math.max(0, 700 - (Date.now() - t0))));
  if (!s || !s.ok) { S.booting = false; S.status = null; update({ error: s?.error || "The backend didn’t respond." }); return; }
  S.booting = false;
  reportDisplay();
  await route();
}
boot();
