#!/usr/bin/env bash
# gopwizard.sh — GopForge-Live all-in-one GOP boot-screen wizard.
#
# One boot disk that:
#   * detects the Mac model and installed GPU(s)
#   * recommends a known-good GOP-enabled vBIOS from a curated catalog
#   * backs up and flashes the GPU vBIOS (amdvbflash / nvflash)
#   * dumps the Mac BootROM (flashrom), injects EnableGop (GopForge), flashes back
#
# Designed to run inside the GRML-FLASH live environment. It never writes to
# hardware without a verified backup and explicit confirmation.
#
# SPDX-License-Identifier: MIT
set -Eeuo pipefail

# --- locate ourselves & shared startup ----------------------------------------
GFL_BIN="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/bootstrap.sh
. "$GFL_BIN/lib/bootstrap.sh"

trap 'err "aborted (line $LINENO)"' ERR

banner() {
  cat <<EOF
${C_INFO}GopForge-Live${C_RESET} $GFL_VERSION
  working dir : $GFL_WORKDIR
  log         : $GFL_LOG
EOF
}

# Write a full snapshot to the log at startup, so even a session where the
# operator can't navigate leaves useful diagnostics on the USB.
log_startup() { gfl_log_session "text wizard"; }

preflight() {
  require_root
  # Locate amdvbflash/nvflash on the GRML-FLASH medium (not on PATH) and stage them.
  locate_flash_tools || true
  [ -n "${GFL_TOOLBIN:-}" ] && [ -d "$GFL_TOOLBIN" ] && case ":$PATH:" in *":$GFL_TOOLBIN:"*) : ;; *) PATH="$GFL_TOOLBIN:$PATH";; esac
  local miss=()
  command -v lspci >/dev/null 2>&1 || miss+=("pciutils(lspci)")
  command -v flashrom >/dev/null 2>&1 || miss+=("flashrom")
  [ "${#miss[@]}" -eq 0 ] || warn "missing (some paths disabled): ${miss[*]}"
}

# ============================================================================
# GPU vBIOS path
# ============================================================================
choose_gpu_index() { # -> echoes chosen array index, or non-zero on cancel
  detect_gpus || { ui_msg "No GPU" "No display adapters detected by lspci."; return 1; }
  local args=() i
  for i in "${!GFL_GPU_BDF[@]}"; do
    args+=("$i" "$(gpu_vendor_label "${GFL_GPU_VENDOR[$i]}") ${GFL_GPU_DEVICE[$i]} — ${GFL_GPU_NAME[$i]}")
  done
  ui_menu "Select GPU" "Which adapter do you want to work on?" "${args[@]}"
}

GFL_SHARE_NOTE="Please share that backup (your card's original firmware): new cards and
firmware versions get supported from originals people post. Attach the .rom in the
MacRumors '2011 iMac Graphics Card Upgrade' thread (the graphical app can package it)."

# Save to USB drive (sessions booted from a DVD keep files in RAM until then).
# Runs the same gfl-api command as the app, so both share one implementation.
flow_save_usb() {
  local api=(env GFL_EXPERT="${GFL_EXPERT:-0}" GFL_MEDIUM="${GFL_MEDIUM:-}" GFL_WORKDIR="$GFL_WORKDIR" bash "$GFL_BIN/gfl-api")
  if [ "$(gfl_storage_kind)" = drive ]; then
    ui_yesno "Saving to a USB drive" "Files already go to $(jq -r '"\(.label) (\(.dev))"' "$GFL_RUN_DIR/drive.json" 2>/dev/null).

Eject it now (so it can be unplugged)?" || return 0
    "${api[@]}" eject-usb >/dev/null 2>"$GFL_TTY" && ui_msg "Ejected" "You can unplug the drive. New files stay in memory until you save again."
    return 0
  fi
  local items=() d label
  while IFS=$'\t' read -r d label; do
    [ -n "$d" ] && items+=( "$d" "$label" )
  done < <("${api[@]}" storage 2>/dev/null | jq -r '.targets[]? | [.dev, ((.label // "") + "  " + .fstype + "  " + ((.size/1e9*10|floor)/10|tostring) + " GB  " + .model)] | @tsv')
  if [ "${#items[@]}" -eq 0 ]; then
    ui_msg "No USB drive found" "Plug in a USB drive formatted FAT32 (MS-DOS) or exFAT, wait a few seconds,
then choose Save to USB drive again."
    return 0
  fi
  d="$(ui_menu "Save to USB drive" "Backups, reports and the log are copied into a gopforge-live folder on
the drive you choose and checked; new files then go straight to it." "${items[@]}")" || return 0
  local out rc=0
  out="$("${api[@]}" save-usb "$d" 2>"$GFL_TTY")" || rc=$?
  if [ "$rc" -eq 0 ]; then
    ui_msg "Saved" "$(jq -r '"\(.copied) copied, \(.skipped) already there. New files now go straight to the drive."' <<<"$out")"
  else
    ui_msg "Not saved" "$(jq -r '.error // "see the log"' <<<"$out" 2>/dev/null || echo "see $GFL_LOG")"
  fi
}

# No hardware write while the backup exists only in RAM (DVD boot) — unless expert.
require_saved_tui() {
  gfl_storage_persistent && return 0
  [ "${GFL_EXPERT:-0}" = 1 ] && return 0
  ui_msg "Save your backups first" "This session started from a disc, so the backup you just took is only in memory.
Nothing will be written until it's on a USB drive too, so it survives a restart
if something goes wrong. Choose a drive next; then run this step again."
  flow_save_usb
  gfl_storage_persistent
}

# Backup the selected adapter's current vBIOS, confirm, then flash $rom.
do_gpu_flash() { # vendorid rom_abs gpu_name
  local ven="$1" rom="$2" name="$3"
  case "$ven" in
    1002)
      ui_textbox "AMD adapters (amdvbflash -i)" <(amd_list)
      local aidx; aidx="$(ui_menu "AMD adapter index" "Pick the amdvbflash adapter index for this card." 0 "index 0" 1 "index 1" 2 "index 2")" || return 0
      local backup; backup="$(amd_backup "$aidx")" || { ui_msg "Backup failed" "Not flashing."; return 0; }
      require_saved_tui || return 0
      confirm_write "AMD vBIOS" "$name (adapter $aidx)" "rom: $(basename "$rom")\nbackup: $backup" no || return 0
      if amd_flash "$aidx" "$rom" no; then
        ui_msg "Done" "AMD flash reported success.\nPower OFF fully before rebooting.\nBackup: $backup\n\n$GFL_SHARE_NOTE"
      else
        ui_msg "Flash failed" "See $GFL_LOG. Restore with:\n  amdvbflash -f -p $aidx $backup"
      fi ;;
    10de)
      ui_textbox "NVIDIA adapters (nvflash --list)" <(nv_list)
      local nidx; nidx="$(ui_menu "NVIDIA index" "Pick the nvflash index for this card." 0 "index 0" 1 "index 1")" || return 0
      local backup; backup="$(nv_backup "$nidx")" || { ui_msg "Backup failed" "Not flashing."; return 0; }
      require_saved_tui || return 0
      confirm_write "NVIDIA vBIOS" "$name (index $nidx)" "rom: $(basename "$rom")\nbackup: $backup" no || return 0
      if nv_flash "$nidx" "$rom"; then
        ui_msg "Done" "NVIDIA flash reported success.\nPower OFF fully before rebooting.\nBackup: $backup\n\n$GFL_SHARE_NOTE"
      else
        ui_msg "Flash failed" "See $GFL_LOG. Backup: $backup"
      fi ;;
    *) ui_msg "Unsupported" "No flasher for vendor $ven." ;;
  esac
}

# Browse the whole fetched ROM library and flash a chosen file (expert path).
browse_library_flash() { # vendorid gpu_name
  local ven="$1" name="$2"
  local items=(); local f l
  while IFS=$'\t' read -r f l; do items+=("$f" "$l"); done < <(library_all_items)
  [ "${#items[@]}" -gt 0 ] || { ui_msg "Empty library" "No ROMs under $GFL_ROMS. Run tools/fetch-roms.sh first."; return 0; }
  local pick; pick="$(ui_menu "ROM library" "Pick any ROM to flash (expert — verify it matches your card!)." "${items[@]}")" || return 0
  local abs; abs="$(resolve_rom "$pick")" || { ui_msg "Not found" "$pick"; return 0; }
  do_gpu_flash "$ven" "$abs" "$name"
}

flow_gpu_vbios() {
  if [ "${GFL_ALLOW_GPU:-0}" != 1 ] && [ "${GFL_EXPERT:-0}" != 1 ]; then
    ui_msg "Not available here" "Guided GPU vBIOS flashing is offered on supported iMacs (2009-2011).
Detected: ${GFL_MACHINE_LABEL:-unknown}."; return 0; fi
  local i; i="$(choose_gpu_index)" || return 0
  local ven="${GFL_GPU_VENDOR[$i]}" dev="${GFL_GPU_DEVICE[$i]}" sub="${GFL_GPU_SUBSYS[$i]}"
  local name="${GFL_GPU_NAME[$i]}"

  detect_mac_model
  # Resolve models dmidecode can't disambiguate (e.g. iMac10,1 A1311 vs A1312).
  GFL_MODEL_KEY="$GFL_MAC_MODEL"
  if model_ambiguous; then
    local vitems=() vk vlbl
    while IFS=$'\t' read -r vk vlbl; do [ -n "$vk" ] && vitems+=("$vk" "$vlbl"); done < <(model_variant_items)
    if [ "${#vitems[@]}" -gt 0 ]; then
      local chosen; chosen="$(ui_menu "Which $GFL_MAC_MODEL exactly?" \
"dmidecode reports only \"$GFL_MAC_MODEL\", which covers different panels that need
different ROMs. Pick your exact model:" "${vitems[@]}")" && GFL_MODEL_KEY="$chosen"
    fi
  fi
  model_profile

  if ! lib_ok; then
    ui_msg "Matrix unavailable" "jq or the ROM matrix is missing; opening the raw library browser."
    browse_library_flash "$ven" "$name"; return 0
  fi

  local cards=(); local cj
  while IFS= read -r cj; do [ -n "$cj" ] && cards+=("$cj"); done < <(matrix_find_cards "$dev" "$name")
  local card=""
  if [ "${#cards[@]}" -eq 0 ]; then
    ui_yesno "No matrix match" \
"Model : ${GFL_MAC_MODEL:-unknown} (panel: $GFL_PANEL)
GPU   : $name ($ven:$dev)

No matrix entry matched this card. Browse the full ROM library and
pick manually?" defaultyes && browse_library_flash "$ven" "$name"
    return 0
  elif [ "${#cards[@]}" -eq 1 ]; then
    card="${cards[0]}"
  else
    # Ambiguous (e.g. shared device id 67df = RX470/RX480/570/580) — let the user pick.
    local args=() k
    for k in "${!cards[@]}"; do args+=("$k" "$(jq -r '.name' <<<"${cards[$k]}")"); done
    local sel; sel="$(ui_menu "Which card exactly?" \
"$ven:$dev matches several boards (shared device id). Pick the one you have." "${args[@]}")" || return 0
    card="${cards[$sel]}"
  fi

  local cname; cname="$(jq -r '.name' <<<"$card")"
  local cnotes; cnotes="$(jq -r '.notes // ""' <<<"$card")"
  local blnote="" bl_note bl_url
  case "$(card_backlight_addon "$card")" in
    yes)   IFS=$'\t' read -r bl_note bl_url < <(backlight_addon_info) || true
           blnote="BACKLIGHT: this card needs the backlight add-on PCB in a 27\" iMac, or the
screen stays dark at boot until macOS starts. ${bl_url:-}
" ;;
    maybe) blnote="BACKLIGHT: on a 27\" iMac this card needs the backlight add-on PCB
(21.5\" models don't).
" ;;
  esac
  ui_msg "Matched: $cname" \
"Model : ${GFL_MODEL_KEY:-$GFL_MAC_MODEL}  (panel: $GFL_PANEL, driver: $GFL_DRIVER)
GPU   : $name ($ven:$dev)
${GFL_MODEL_NOTE:+Model note: $GFL_MODEL_NOTE
}${cnotes:+Card note : $cnotes
}${blnote}

Next screen ranks the ROMs for this card:
  ✓ suitable   · usable, see note   ⚠ caution   ✗ won't work on this model
Only EG / EG91 (EnableGop) firmware shows the boot picker by itself.
✗ ROMs (a method known-broken on this model, e.g. EG2 on iMac10,1 A1312)
are BLOCKED unless the Expert override is on."

  # Build the ranked candidate menu.
  local items=(); local f l
  while IFS=$'\t' read -r f l; do items+=("$f" "$l"); done < <(card_menu_items "$card" "$dev")
  items+=("__BROWSE__" "» Browse the entire ROM library instead")
  local pick; pick="$(ui_menu "ROMs for $cname" "Choose a ROM to flash." "${items[@]}")" || return 0

  if [ "$pick" = "__BROWSE__" ]; then browse_library_flash "$ven" "$name"; return 0; fi

  # Hard-block a ROM whose method the model_rule forbids (e.g. EG2 white-screens
  # on iMac10,1 A1312). Expert override bypasses.
  local pmethod; pmethod="$(rom_method_of "$card" "$pick")"
  if [ -n "$GFL_FORBID" ] && [ -n "$pmethod" ] && [ "${GFL_EXPERT:-0}" != 1 ]; then
    case ",$GFL_FORBID," in *",$pmethod,"*)
      ui_msg "Blocked for this model" \
"${pmethod^^} is known-broken on ${GFL_MODEL_KEY:-$GFL_MAC_MODEL}
(e.g. EG2 gives a white screen on the iMac10,1 A1312 27\").

Pick an EG (EnableGop) ROM instead. (This block can only be bypassed via the
Expert override on the main menu.)"
      return 0 ;;
    esac
  fi

  local abs; abs="$(resolve_rom "$pick")" || { ui_msg "Not found" "$pick — run tools/fetch-roms.sh."; return 0; }
  do_gpu_flash "$ven" "$abs" "$name"
}

# ============================================================================
# BootROM (EnableGop) path
# ============================================================================
flow_bootrom() {
  if [ "${GFL_ALLOW_BOOTROM:-0}" != 1 ] && [ "${GFL_EXPERT:-0}" != 1 ]; then
    ui_msg "Not available here" "The BootROM / GopForge path applies to classic Mac Pro 4,1/5,1 only.
Detected: ${GFL_MACHINE_LABEL:-unknown}."; return 0; fi
  bootrom_tools_ok || { ui_msg "Missing tools" "flashrom/perl/GopForge not all present. See docs/INSTALL.md and tools/fetch-vendor.sh."; return 0; }
  detect_mac_model
  ui_yesno "BootROM EnableGop" \
"Detected system: ${GFL_MAC_MODEL:-<unknown / non-Apple>}

This will:
  1. dump the system BootROM (flashrom)
  2. let GopForge identify + inject EnableGop
  3. write the patched BootROM back (flashrom)

Flashing the BootROM can brick the machine. A CH341A hardware
recovery path is strongly recommended (docs/RECOVERY.md). Continue?" \
    || return 0

  local dump; dump="$(bootrom_dump)" || { ui_msg "Dump failed" "See $GFL_LOG."; return 0; }

  local checkout; checkout="$(mktemp)"; bootrom_check "$dump" >"$checkout" 2>&1 || true
  ui_textbox "GopForge --check" "$checkout"; rm -f "$checkout"

  # GopForge itself refuses non-4,1/5,1 images on --inject, so we can offer it.
  local variant
  variant="$(ui_menu "EnableGop variant" \
"standard = most GPUs with real GOP in their vBIOS.
direct   = GPUs needing DirectGopRendering (e.g. some Vega)." \
    standard "Standard EnableGop" direct "EnableGopDirect")" || return 0

  local patched; patched="$(bootrom_inject "$dump" "$variant")" \
    || { ui_msg "Injection failed" "See $GFL_LOG. Nothing was written to hardware."; return 0; }

  require_saved_tui || return 0
  confirm_write "Mac BootROM" "${GFL_MAC_MODEL:-BootROM} ($GFL_FLASHROM_PROG)" \
    "backup: $dump\npatched: $patched" yes || { ui_msg "Cancelled" "Backup kept at $dump."; return 0; }

  local rc=0; bootrom_chip_matches "$dump" || rc=$?
  local blk
  if [ "$rc" -le 1 ] && blk="$(bootrom_write_blocked "$patched")"; then
    ui_msg "Boot ROM is write-protected" \
"flashrom reports these ranges read-only in this session:
$blk
EnableGop can't be written now; nothing was written.

$GFL_FLASH_MODE_HELP"
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    ui_msg "Not written" \
"$( [ "$rc" -eq 1 ] && echo "The Boot ROM changed since the backup was taken (NVRAM is written by the
firmware), so the patched image is out of date. Nothing was written —
run this again to take a fresh backup and patch." || echo "Re-reading the Boot ROM failed, so nothing was written. See $GFL_LOG." )"
    return 0
  fi

  if bootrom_write "$patched"; then
    ui_msg "Done" \
"BootROM written. Power OFF fully (not just reboot).

Test: hold ⌥ (Option) at power-on for the native picker. On a non-native
GPU the screen may stay black until the picker — that can still be success.
If nothing appears, the GPU likely needs GOP in its vBIOS too (GPU path).
Backup: $dump"
  else
    ui_msg "Write failed" \
"flashrom reported a write error. The BootROM may be unchanged (Apple SPI
lock) or partially written. DO NOT power off if a re-flash is running.
See docs/RECOVERY.md. Backup: $dump"
  fi
}

# ============================================================================
# Read-only helpers
# ============================================================================
flow_dumps() {
  local ab="${GFL_ALLOW_BOOTROM:-0}" ag="${GFL_ALLOW_GPU:-0}"
  [ "${GFL_EXPERT:-0}" = 1 ] && { ab=1; ag=1; }
  local args=()
  [ "$ag" = 1 ] && args+=( gpu "Save a GPU vBIOS" )
  [ "$ab" = 1 ] && args+=( rom "Save the system BootROM" )
  args+=( back "Back" )
  local c
  c="$(ui_menu "Read-only dumps" "Take a backup without flashing anything." "${args[@]}")" || return 0
  case "$c" in
    gpu)
      local i; i="$(choose_gpu_index)" || return 0
      case "${GFL_GPU_VENDOR[$i]}" in
        1002) local x; x="$(ui_menu "AMD index" "adapter index" 0 0 1 1 2 2)" && amd_backup "$x" >/dev/null && ui_msg "Saved" "See $GFL_WORKDIR/video/Backups";;
        10de) local x; x="$(ui_menu "NV index" "index" 0 0 1 1)" && nv_backup "$x" >/dev/null && ui_msg "Saved" "See $GFL_WORKDIR/video/Backups";;
        *) ui_msg "Unsupported" "vendor ${GFL_GPU_VENDOR[$i]}";;
      esac ;;
    rom)
      bootrom_tools_ok && { local d; d="$(bootrom_dump)" && ui_msg "Saved" "$d"; } || ui_msg "Missing" "flashrom not available." ;;
  esac
}

# Full hardware report (CPUs, memory modules, graphics, Wi-Fi, Bluetooth, drives …),
# shown and saved to gopforge-live/reports/ on the USB.
flow_hardware() {
  local t f
  t="$(mktemp)"; f="$GFL_WORKDIR/reports/hardware-$(date +%Y%m%d-%H%M%S).txt"
  info "collecting the hardware report (up to a minute) …"
  if python3 "$GFL_LIB/hwreport.py" save "$f" >/dev/null 2>&1; then
    { echo "Saved to: $f"; echo "(includes serial numbers and MAC addresses)"; echo; cat "$f"; } >"$t"
    _log TUI "hardware report saved: $f"
  else
    { detect_report; echo; echo "(full report unavailable — basic detection only)"; } >"$t" 2>&1
  fi
  { echo; echo "Machine class: $GFL_MACHINE_CLASS (bootrom=$GFL_ALLOW_BOOTROM gpu=$GFL_ALLOW_GPU expert=$GFL_EXPERT)"; echo "$GFL_MACHINE_NOTE"; } >>"$t"
  ui_textbox "Hardware report" "$t"; rm -f "$t"
}

# Put a saved backup back. The write and all of its gates live in gfl-api
# (restore-bootrom / restore-gpu), shared with the graphical app.
flow_restore() {
  local ab="${GFL_ALLOW_BOOTROM:-0}" ag="${GFL_ALLOW_GPU:-0}" f n=0 args=()
  [ "${GFL_EXPERT:-0}" = 1 ] && { ab=1; ag=1; }
  local -a files=()
  if [ "$ab" = 1 ]; then
    for f in "$GFL_WORKDIR"/firmware/Backups/*.rom; do
      [ -f "$f" ] || continue; case "$f" in *-enablegop.rom) continue ;; esac
      files+=("$f"); n=$((n+1)); args+=( "$n" "Boot ROM   $(basename "$f")" )
    done
  fi
  if [ "$ag" = 1 ]; then
    for f in "$GFL_WORKDIR"/video/Backups/*.rom; do
      [ -f "$f" ] || continue
      files+=("$f"); n=$((n+1)); args+=( "$n" "GPU        $(basename "$f")" )
    done
  fi
  [ "$n" -gt 0 ] || { ui_msg "Restore" "No backups on this USB yet."; return 0; }
  local c; c="$(ui_menu "Restore a backup" "Pick the backup to write back." "${args[@]}")" || return 0
  f="${files[$((c-1))]}"

  local cmd confirm target
  case "$f" in
    */firmware/Backups/*)
      cmd=(restore-bootrom "$f"); confirm="RESTORE BOOTROM"; target="Mac BootROM (${GFL_MAC_MODEL:-this Mac})" ;;
    */video/Backups/amd-adapter*)
      local i; i="$(basename "$f" | sed -E 's/^amd-adapter([0-9]+)-.*/\1/')"
      cmd=(restore-gpu amd "$i" "$f"); confirm="RESTORE"; target="AMD adapter $i" ;;
    */video/Backups/nvidia-idx*)
      local i; i="$(basename "$f" | sed -E 's/^nvidia-idx([0-9]+)-.*/\1/')"
      cmd=(restore-gpu nvidia "$i" "$f"); confirm="RESTORE"; target="NVIDIA card $i" ;;
    *) ui_msg "Restore" "Can't tell which device $(basename "$f") belongs to."; return 0 ;;
  esac
  confirm_write "restore backup" "$target" "backup: $(basename "$f")" yes || return 0

  local out rc=0
  out="$(GFL_CONFIRM="$confirm" GFL_EXPERT="${GFL_EXPERT:-0}" GFL_MEDIUM="${GFL_MEDIUM:-}" GFL_WORKDIR="$GFL_WORKDIR" \
         bash "$GFL_BIN/gfl-api" "${cmd[@]}" 2>"$GFL_TTY")" || rc=$?
  if [ "$rc" -eq 0 ]; then
    ui_msg "Restored" "$(basename "$f") was written back to $target.
Shut down completely to finish."
  else
    ui_msg "Not restored" "$(jq -r '.error // "see the log"' <<<"$out" 2>/dev/null || echo "see $GFL_LOG")"
  fi
}

# ============================================================================
main_menu() {
  machine_profile
  GFL_EXPERT="${GFL_EXPERT:-0}"
  while true; do
    # Effective allowances (expert override unlocks everything).
    local ab="$GFL_ALLOW_BOOTROM" ag="$GFL_ALLOW_GPU"
    [ "$GFL_EXPERT" = 1 ] && { ab=1; ag=1; }

    local args=( detect "Detect hardware (full report)" )
    [ "$ag" = 1 ] && args+=( gpu "GPU vBIOS GOP flash (guided)" )
    [ "$ab" = 1 ] && args+=( rom "Add GOP cMP — Boot ROM EnableGop (dump→patch→flash)" )
    { [ "$ag" = 1 ] || [ "$ab" = 1 ]; } && args+=( dump "Read-only backups" restore "Restore a backup" )
    if [ "$GFL_ALLOW_BOOTROM" = 0 ] && [ "$GFL_ALLOW_GPU" = 0 ]; then
      if [ "$GFL_EXPERT" = 1 ]; then args+=( expert "Expert override: ON — disable it" )
      else                          args+=( expert "Expert override: unlock paths anyway" ); fi
    fi
    case "$(gfl_storage_kind)" in
      ram)   args+=( save "Save to USB drive — files are only in memory" ) ;;
      drive) args+=( save "Saving to a USB drive — eject it" ) ;;
    esac
    args+=( log "View log" quit "Quit" )

    local gate
    if   [ "$ag" = 1 ] && [ "$GFL_MACHINE_CLASS" = imac-gpu ]; then gate="→ guided GPU vBIOS flashing"
    elif [ "$ab" = 1 ] && [ "$GFL_MACHINE_CLASS" = cmp-bootrom ]; then gate="→ BootROM EnableGop (GopForge)"
    elif [ "$GFL_EXPERT" = 1 ]; then gate="→ EXPERT: all paths unlocked (gating ignored)"
    else gate="→ no guided actions for this machine"; fi

    local c
    c="$(ui_menu "GopForge-Live $GFL_VERSION" \
"Machine: $GFL_MACHINE_LABEL  [$GFL_MACHINE_CLASS]
$gate

$GFL_MACHINE_NOTE" "${args[@]}")" || break
    case "$c" in
      detect) flow_hardware ;;
      gpu)    flow_gpu_vbios ;;
      rom)    flow_bootrom ;;
      dump)   flow_dumps ;;
      restore) flow_restore ;;
      save)   flow_save_usb ;;
      expert)
        if [ "$GFL_EXPERT" = 1 ]; then GFL_EXPERT=0; warn "expert override disabled"
        elif ui_yesno "Enable expert override?" \
"This machine ($GFL_MACHINE_LABEL) is not a supported target, so guided flashing
is disabled for your safety.

Expert override unlocks BOTH the GPU vBIOS and BootROM paths regardless of the
detected machine. Flashing the wrong target can permanently brick hardware and
there is no guided safety net. Only continue if you know exactly what you are
doing. Enable?"; then GFL_EXPERT=1; warn "EXPERT OVERRIDE ENABLED"; fi ;;
      log)    [ -f "$GFL_LOG" ] && ui_textbox "Log" "$GFL_LOG" || ui_msg "Log" "empty" ;;
      quit)   break ;;
    esac
  done
}

# --- CLI --------------------------------------------------------------------
case "${1:-}" in
  --version) echo "$GFL_VERSION"; exit 0 ;;
  --detect)  preflight; detect_report; machine_profile
             echo; echo "Machine class: $GFL_MACHINE_CLASS (bootrom=$GFL_ALLOW_BOOTROM gpu=$GFL_ALLOW_GPU)"
             echo "$GFL_MACHINE_NOTE"; exit 0 ;;
  --help|-h)
    cat <<EOF
GopForge-Live $GFL_VERSION
Usage: sudo gopwizard.sh [--detect|--version|--help]
  (no args)  launch the interactive wizard
  --detect   print a hardware report and exit
Docs: docs/WORKFLOW.md, docs/RECOVERY.md
EOF
    exit 0 ;;
esac

banner
preflight
log_startup
main_menu
info "bye"; sync 2>/dev/null || true
