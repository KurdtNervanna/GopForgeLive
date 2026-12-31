// Advanced — tools for people who build graphics firmware: strip the legacy VGA code
// (Ausdauersportler's vbios-strip) and add EnableGop (OpenCore's vBiosInsert.sh).
// Building only makes new files. Flashing a built one needs Expert Mode and a fresh backup
// (gfl-api enforces both); files that were only stripped can't be flashed.
import { html, when, fmtBytes, basename, shortHash } from "../dom.js";
import { icon, sq } from "../icons.js";
import { fileArt } from "../art.js";
import { api } from "../api.js";
import { S, actions, update, openSheet, runJob, jobRunning, refreshStatus, toast } from "../core.js";
import { section, callout, jobBlock, fileCard, methodBadge, saveFirstCallout } from "../components.js";
import { romTitle } from "../macs.js";

export const title = "Advanced";
const A = { unlocked: false, q: "", source: null, variant: null, job: null, flash: null };   // forgotten when the app restarts
const HAS_GOP = ["gop", "lvds", "orig"];
const DRIVERS = [
  ["standard", "EnableGop 1.4", "OpenCore’s standard driver, for most cards."],
  ["direct", "EnableGopDirect 1.4", "For cards that need direct GOP rendering. Slower and about 9 KB larger."],
  ["imac9", "EnableGop91", "Ausdauersportler’s version. Only for the iMac9,1."],
];
const made = () => (S.backups?.files || []).filter((f) => f.kind === "stripped" || f.kind === "built");
const cardBackups = () => (S.backups?.files || []).filter((f) => f.kind === "vbios" && f.name.startsWith("amd-"));

async function loadFiles() {
  const b = await api.get("/api/backups");
  if (b.ok) S.backups = b;
}

export async function enter() {
  A.variant ??= S.status?.machine.model === "iMac9,1" ? "imac9" : "standard";
  const [l] = await Promise.all([S.library ? null : api.get("/api/library"), loadFiles()]);
  if (l) S.library = l.ok ? l.roms : [];
  update();
}

async function run(action, args, title) {
  if (!A.source || jobRunning()) return;
  A.job = null;
  const job = await runJob(action, { source: A.source.id, ...args }, { owner: "adv", title });
  A.job = job;
  if (job?.state === "done") { await loadFiles(); await refreshStatus(); }
  update();
}

// --------------------------------------------------------- flash a built file --
async function startFlash(path) {
  A.flash = { file: made().find((f) => f.path === path), adapters: null, adapter: null, backup: null, done: false, error: null };
  update();
  document.getElementById("scroller").scrollTop = 0;
  const a = await api.get("/api/adapters?vendor=amd");
  if (!A.flash) return;
  A.flash.adapters = a.ok ? a : { ok: false, error: a.error, indices: [], raw: "" };
  if (a.ok && a.indices.length === 1) A.flash.adapter = a.indices[0];     // several: the person has to choose
  update();
}

async function backUpCard() {
  const f = A.flash;
  const job = await runJob("backup-gpu", { vendor: "amd", index: f.adapter }, { owner: "adv-flash", title: "Saving the card’s firmware…" });
  if (job?.state === "done") { f.backup = job.result.backup; await loadFiles(); await refreshStatus(); }
  else if (job) toast("bad", "Backup failed", job.result?.error || "See the details.");
  update();
}

function askFlash() {
  const f = A.flash;
  openSheet({
    kind: "confirm", tone: "danger", title: "Flash untested firmware?",
    body: html`You built this firmware yourself and nobody has tried it on a card. If it’s wrong, the screen can stay black, and you’d need
      another card, SSH or a CH341A to put your backup back. <strong>Don’t turn off the Mac</strong> while it runs.`,
    rows: [["Adapter", `AMD #${f.adapter}`], ["New firmware", f.file.name], ["Your backup", f.backup.name]],
    phrase: "FLASH", action: "Flash Firmware",
    onConfirm: async (confirm) => {
      const job = await runJob("flash-gpu", { vendor: "amd", index: f.adapter, rom: f.file.path, backup: f.backup.path, model: "" },
        { owner: "adv-flash", confirm, hud: true, title: "Flashing graphics firmware", sub: "This takes under a minute." });
      if (job?.state === "done") { f.done = true; f.error = null; toast("ok", "Graphics firmware written", "Shut down completely to finish.", 9000); }
      else if (job) { f.error = job.result?.error || "See the details."; toast("bad", job.state === "refused" ? "Nothing was written" : "Flashing failed", f.error, 12000); }
      update();
    },
  });
}

function flasher() {
  const f = A.flash; const a = f.adapters; const busy = jobRunning();
  const j = S.job?.owner === "adv-flash" ? S.job : null;
  const ram = S.status.storage.kind === "ram";
  if (f.done) return html`<div class="panel">
    ${callout("success", "Firmware written", html`Shut down completely, then turn the Mac on holding ⌥ Option. If the screen stays black, put back
      <span class="mono select-text">${f.backup.name}</span> using <strong>Backups › Restore</strong> with another card fitted, or over SSH.`)}
    <div class="btn-row"><button class="btn" data-act="adv-flash-close">Done</button><span class="grow"></span>
      <button class="btn primary" data-act="system" data-do="poweroff">${icon("power")} Shut Down</button></div></div>`;
  return html`<div class="panel">
    ${callout("danger", "Untested firmware", "You built this yourself. Only continue if you can recover the card with a CH341A or another graphics card.")}
    <div style="margin-top:var(--s4)">${fileCard(f.file, "built")}</div>
    ${section("Card to flash", !a ? html`<p class="muted">Reading adapters…</p>`
      : !a.ok || !a.indices.length ? callout("danger", "No AMD card found", a.error || "amdvbflash didn’t list any adapter.")
      : html`<div class="segmented">${a.indices.map((i) => html`<button class="${i === f.adapter ? "on" : ""}" data-act="adv-adapter" data-i="${i}" ${busy ? "disabled" : ""}>#${i}</button>`)}</div>
        <div class="console" style="margin-top:var(--s3)">${a.raw}</div>`)}
    ${when(f.backup, () => section("Backup of this card", fileCard(f.backup, "vbios")))}
    ${saveFirstCallout("Flashing")}
    ${jobBlock(j, { running: j?.title, done: j?.action === "backup-gpu" ? "Backup saved" : "Firmware written", failed: j?.state === "refused" ? "Nothing was written" : "Didn’t complete" })}
    <div class="btn-row"><button class="btn" data-act="adv-flash-close" ${busy ? "disabled" : ""}>Cancel</button><span class="grow"></span>
      ${f.backup ? html`<button class="btn destructive" data-act="adv-flash-go" ${busy || ram || !S.status.expert ? "disabled" : ""}>${icon("bolt")} Flash…</button>`
        : html`<button class="btn primary" data-act="adv-backup" ${busy || f.adapter === null || !a?.ok ? "disabled" : ""}>${icon("download")} Back Up This Card</button>`}</div>
  </div>`;
}

Object.assign(actions, {
  "adv-flash": (el) => { if (!jobRunning() && S.status.expert) startFlash(el.dataset.path); },
  "adv-flash-close": () => { if (!jobRunning()) { A.flash = null; update(); } },
  "adv-adapter": (el) => { if (!jobRunning()) { Object.assign(A.flash, { adapter: Number(el.dataset.i), backup: null }); update(); } },
  "adv-backup": backUpCard,
  "adv-flash-go": askFlash,
  "adv-unlock": () => openSheet({
    kind: "confirm", tone: "danger", title: "Only for people who build firmware",
    body: html`These tools make <strong>untested</strong> graphics firmware. Flashing a bad file can leave a card dead until its chip is
      reprogrammed with a clip and a CH341A. If you just want the boot picker, use <strong>Graphics Card</strong> instead.`,
    phrase: "I BUILD FIRMWARE", action: "Open Advanced Tools",
    onConfirm: () => { A.unlocked = true; update(); },
  }),
  "adv-pick": (el) => {
    if (jobRunning()) return;
    A.source = { id: el.dataset.id, method: el.dataset.m }; A.job = null; update();
    document.getElementById("scroller").scrollTop = 0;
  },
  "adv-clear": () => { if (!jobRunning()) { A.source = null; A.job = null; update(); } },
  "adv-variant": (el) => { A.variant = el.dataset.v; update(); },
  "adv-build": () => run("add-enablegop", { variant: A.variant }, "Adding EnableGop…"),
  "adv-strip": () => run("strip-vbios", {}, "Stripping legacy code…"),
});

export function onInput(el) {
  if (el.id !== "adv-q") return false;
  A.q = el.value; update();
  return true;
}

function result(j) {
  const r = j?.result;
  if (j?.state !== "done") return "";
  if (!r.file) return callout("info", "This firmware is already compact", `${fmtBytes(r.room)} free for drivers. No new file was made.`);
  return html`${fileCard(r.file, r.built ? "built" : "stripped")}
    <div style="margin-top:var(--s4)">${r.built
      ? callout("warn", "Not tested on any card",
        html`${r.driver} was added${r.stripped ? " after stripping the legacy code to make room" : ""}, and the file passed its structure checks.
          That doesn’t prove it works on your card. Flashing it needs Expert Mode, and you should have a CH341A ready.
          ${when(r.stripped, () => "Don’t expect a picture when starting in legacy BIOS mode.")}`)
      : callout("info", `${fmtBytes(r.freed)} freed, ${fmtBytes(r.room)} free for drivers`,
        "EnableGop hasn’t been added to this file, so it shows no boot picker by itself.")}</div>`;
}

function builder() {
  const s = A.source; const busy = jobRunning();
  const j = A.job || (S.job?.owner === "adv" && S.job.state === "running" ? S.job : null);
  const canBuild = HAS_GOP.includes(s.method) || s.method === "backup";
  return html`<div class="panel">
    <div class="row" style="padding-left:0;padding-right:0">${sq("layers", "indigo")}
      <div class="main-col"><div class="title select-text" style="word-break:break-all">${basename(s.id)}</div>
        <div class="subtitle">Starting point. This file is not changed.</div></div>
      <button class="btn" data-act="adv-clear" ${busy ? "disabled" : ""}>Choose Another</button></div>
    ${when(canBuild, () => section("Driver to add", html`<div class="choices">${DRIVERS.map(([v, n, d]) => html`
      <button class="choice ${A.variant === v ? "on" : ""}" data-act="adv-variant" data-v="${v}" ${busy ? "disabled" : ""}>
        <span class="radio"></span><span class="c-title">${n}</span><span class="c-body">${d}</span></button>`)}</div>`,
      "The legacy VGA code is stripped first, but only if there isn’t enough room."),
      () => callout("info", "Only stripping is available", "EnableGop needs AMD’s GOP driver, which this kind of firmware doesn’t have."))}
    ${jobBlock(j, { running: j?.title, done: j?.result?.file ? "File saved" : "Nothing to strip", failed: "No file was made" })}
    ${when(j?.state === "done", () => html`<div style="margin-top:var(--s4)">${result(j)}</div>`)}
    <div class="btn-row"><span class="grow"></span>
      <button class="btn ${canBuild ? "" : "primary"}" data-act="adv-strip" ${busy ? "disabled" : ""}>Only Strip Legacy Code</button>
      ${when(canBuild, () => html`<button class="btn primary" data-act="adv-build" ${busy ? "disabled" : ""}>${icon("wrench")} Add EnableGop</button>`)}</div>
  </div>`;
}

function chooser() {
  const q = A.q.trim().toLowerCase();
  const roms = (S.library || []).filter((r) => !["eg", "eg91"].includes(r.method) && (!q || r.file.toLowerCase().includes(q)));
  const row = (id, m, badge, name, sub) => html`<div class="row">${badge}
    <div class="main-col"><div class="title select-text" style="word-break:break-all">${name}</div><div class="subtitle mono">${sub}</div></div>
    <button class="btn" data-act="adv-pick" data-id="${id}" data-m="${m}" aria-label="Choose ${name}">Choose</button></div>`;
  const backups = cardBackups();
  return html`
    ${when(backups.length, () => section("Your card’s firmware", html`<div class="group">
      ${backups.map((f) => row(f.path, "backup", sq("archive", "purple"), f.name, f.modified || ""))}</div>`))}
    ${section("ROM Library", html`<div class="search" style="margin-bottom:var(--s3)">${icon("search")}<input id="adv-q" data-input="adv" placeholder="Search by card, e.g. M5100" value="${A.q}" autocomplete="off" spellcheck="false"></div>
      <div class="group">${roms.length ? roms.map((r) => row(r.file, r.method, methodBadge(r.method), romTitle(r.file), r.file))
        : html`<div class="row"><span class="muted">${S.library ? "No matches" : "Loading…"}</span></div>`}</div>`,
      "Ready-made EnableGop firmware isn’t listed, because it already has the driver.")}`;
}

export function render() {
  const head = html`<div class="page-head"><h1 class="t-large">Advanced</h1>
    <p>Build graphics firmware: strip the legacy VGA code and add EnableGop.</p></div>`;
  if (!A.unlocked) return html`<div class="page">${head}
    ${callout("danger", "Don’t use this unless you build firmware yourself",
      html`You don’t need it to get the boot picker. <strong>Graphics Card</strong> already has ready-made EnableGop firmware for the supported cards.
        What you make here is untested, and flashing a bad file can leave a card dead until its chip is reprogrammed.`)}
    <div class="btn-row"><button class="btn primary" data-act="go" data-to="gpu">${icon("gpu")} Go to Graphics Card</button><span class="grow"></span>
      <button class="btn" data-act="adv-unlock">${icon("lock")} Open Advanced Tools…</button></div></div>`;
  const files = made();
  return html`<div class="page">${head}
    ${A.flash && S.status.expert ? flasher() : html`
      ${callout("warn", "Building only makes a file", S.status.expert
        ? "Your card isn’t touched until you choose Flash… next to a finished file below."
        : "Your card isn’t touched. Flashing firmware you built needs Expert Mode, in Settings.")}
      <div style="margin-top:var(--s5)">${A.source ? builder() : chooser()}</div>`}
    ${when(files.length, () => section("Files you’ve made", html`<div class="group">${files.map((f) => html`<div class="row tall">
        <div style="width:40px">${fileArt(f.kind)}</div>
        <div class="main-col"><div class="title select-text" style="word-break:break-all">${f.name}</div>
          <div class="subtitle">${f.kind === "built" ? "EnableGop added, untested" : "Stripped, no EnableGop"} · ${f.modified || ""} · <span class="mono" title="${f.sha256}">SHA-256 ${shortHash(f.sha256)}</span></div></div>
        <span class="pill">${fmtBytes(f.size)}</span>
        ${when(f.kind === "built" && S.status.expert, () => html`<button class="btn" data-act="adv-flash" data-path="${f.path}" ${jobRunning() ? "disabled" : ""}>Flash…</button>`)}</div>`)}</div>`,
      html`Folders: <span class="mono">gopforge-live/video/Built</span> and <span class="mono">gopforge-live/video/Stripped</span>.`))}
    <div class="section-foot" style="margin-top:var(--s5)">Uses vbios-strip by Ausdauersportler (GPL-3.0) and vBiosInsert.sh by Mike Beaton from OpenCore (BSD-3-Clause).</div>
  </div>`;
}
