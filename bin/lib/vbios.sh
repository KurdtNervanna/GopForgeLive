# shellcheck shell=bash
# vbios.sh — GPU vBIOS backup + flash (AMD via amdvbflash, NVIDIA via nvflash).
# Every flash path here takes a mandatory verified backup first.
#
# GRML-FLASH ships amdvbflash/nvflash as binaries under <medium>/flash/video —
# NOT on PATH (its README runs them as ./amdvbflash). locate_flash_tools() finds
# them and stages them into a tmpfs (the FAT medium can mount noexec), setting
# GFL_AMDVBFLASH / GFL_NVFLASH. flashrom is a normal PATH install in GRML.

GFL_AMDVBFLASH="${GFL_AMDVBFLASH:-}"
GFL_NVFLASH="${GFL_NVFLASH:-}"
GFL_TOOLBIN="/tmp/gopforge-bin"

# Copy a tool into tmpfs and mark it executable; echo the staged path.
_stage_tool() { # srcpath
  local src="$1" dst
  [ -n "$src" ] && [ -f "$src" ] || return 1
  mkdir -p "$GFL_TOOLBIN" 2>/dev/null || return 1
  dst="$GFL_TOOLBIN/$(basename "$src")"
  cp -f "$src" "$dst" 2>/dev/null && chmod +x "$dst" 2>/dev/null && { echo "$dst"; return 0; }
  return 1
}

# Locate amdvbflash + nvflash on the live medium (or PATH) and stage them.
locate_flash_tools() {
  local vdir="" d found
  for d in "${GFL_MEDIUM:-}" /run/live/persistence/* /lib/live/mount/persistence/* \
           /run/live/medium /lib/live/mount/medium /cdrom /live/image; do
    [ -n "$d" ] || continue
    [ -d "$d/flash/video" ] && { vdir="$d/flash/video"; break; }
  done
  if [ -z "$vdir" ]; then
    found="$(find /run/live /lib/live/mount /cdrom -maxdepth 6 -type f -iname 'amdvbflash*' 2>/dev/null | head -n1)"
    [ -n "$found" ] && vdir="$(dirname "$found")"
  fi

  # AMD: prefer the plain Linux binary, then the versioned one.
  if [ -z "$GFL_AMDVBFLASH" ]; then
    for found in "$vdir/amdvbflash" "$vdir"/amdvbflash-*; do
      [ -f "$found" ] && { GFL_AMDVBFLASH="$(_stage_tool "$found")" && break; }
    done
    [ -z "$GFL_AMDVBFLASH" ] && command -v amdvbflash >/dev/null 2>&1 && GFL_AMDVBFLASH="$(command -v amdvbflash)"
  fi
  # NVIDIA: prefer the Linux nvflash, then generic.
  if [ -z "$GFL_NVFLASH" ]; then
    for found in "$vdir/nvflash_linux" "$vdir/nvflash64" "$vdir/nvflash"; do
      [ -f "$found" ] && { GFL_NVFLASH="$(_stage_tool "$found")" && break; }
    done
    [ -z "$GFL_NVFLASH" ] && command -v nvflash >/dev/null 2>&1 && GFL_NVFLASH="$(command -v nvflash)"
  fi
  GFL_FLASHVIDEO_DIR="$vdir"
  [ -n "$GFL_AMDVBFLASH" ] || [ -n "$GFL_NVFLASH" ]
}

amd_present() { [ -n "$GFL_AMDVBFLASH" ] && [ -x "$GFL_AMDVBFLASH" ]; }
nv_present()  { [ -n "$GFL_NVFLASH" ]   && [ -x "$GFL_NVFLASH" ]; }

# --- AMD ---------------------------------------------------------------------
amd_list() { "$GFL_AMDVBFLASH" -i 2>&1; }

amd_backup() { # adapter_index
  amd_present || { err "amdvbflash not found on the medium"; return 1; }
  local idx="$1" dir out
  dir="$(gfl_backup_dir video/Backups)"
  out="$dir/amd-adapter${idx}-$(date +%Y%m%d-%H%M%S).rom"
  info "reading current AMD vBIOS (adapter $idx) …"
  _run_logged "$GFL_AMDVBFLASH" -s "$idx" "$out" || { err "amdvbflash -s failed"; return 1; }
  verify_dump "$out" || return 1
  echo "$out"
}

amd_flash() { # adapter_index rom force(yes/no)
  amd_present || { err "amdvbflash not found on the medium"; return 1; }
  local idx="$1" rom="$2" force="${3:-no}"
  [ -f "$rom" ] || { err "ROM not found: $rom"; return 1; }
  info "flashing AMD adapter $idx with $(basename "$rom") …"
  local rc=0
  if [ "$force" = yes ]; then _run_logged "$GFL_AMDVBFLASH" -f -p "$idx" "$rom" || rc=$?
  else                        _run_logged "$GFL_AMDVBFLASH"    -p "$idx" "$rom" || rc=$?; fi
  [ $rc -eq 0 ] && ok "amdvbflash reported success" || err "amdvbflash exit $rc"
  return $rc
}

# --- NVIDIA ------------------------------------------------------------------
nv_list() { "$GFL_NVFLASH" --list 2>&1; }

nv_backup() { # index
  nv_present || { err "nvflash not found on the medium"; return 1; }
  local idx="$1" dir out
  dir="$(gfl_backup_dir video/Backups)"
  out="$dir/nvidia-idx${idx}-$(date +%Y%m%d-%H%M%S).rom"
  info "reading current NVIDIA vBIOS (index $idx) …"
  _run_logged "$GFL_NVFLASH" -i"$idx" --save "$out" || { err "nvflash --save failed"; return 1; }
  verify_dump "$out" || return 1
  echo "$out"
}

nv_flash() { # index rom
  nv_present || { err "nvflash not found on the medium"; return 1; }
  local idx="$1" rom="$2"
  [ -f "$rom" ] || { err "ROM not found: $rom"; return 1; }
  info "disabling write protect on index $idx …"
  "$GFL_NVFLASH" -i"$idx" --protectoff >/dev/null 2>&1 || warn "protectoff returned non-zero (may be fine)"
  info "flashing NVIDIA index $idx with $(basename "$rom") …"
  local rc=0
  _run_logged "$GFL_NVFLASH" -i"$idx" -6 "$rom" || rc=$?
  "$GFL_NVFLASH" -i"$idx" --protecton >/dev/null 2>&1 || true
  [ $rc -eq 0 ] && ok "nvflash reported success" || err "nvflash exit $rc"
  return $rc
}

# --- strip legacy VGA code ---------------------------------------------------
# Ausdauersportler's vbios-strip (GPL-3.0, run as a separate program) moves the EFI part
# of an AMD vBIOS down over the legacy VGA code, making room for EnableGop. It refuses
# every image whose structure it can't prove safe. Only files are read and written here.
GFL_STRIP="$GFL_ROOT/vendor/vbios-strip/cli.py"
GFL_EFI_LIMIT=131072        # EFI images have to end within the first 128 KiB

# Copy a finished file to <base>.rom, or <base>-2.rom… if a different file has that name.
_save_new() { # tmpfile base -> path
  local out="$2.rom" i=2
  while [ -e "$out" ] && ! cmp -s "$1" "$out"; do out="$2-$i.rom"; i=$((i+1)); done
  [ -e "$out" ] || cp "$1" "$out" || { rm -f "$out"; return 1; }
  cmp -s "$1" "$out" || { rm -f "$out"; return 1; }
  sync 2>/dev/null || true
  echo "$out"
}

vbios_strip() { # src outdir -> one JSON line {status: stripped|nothing|unsupported|error, ...}
  local src="$1" outdir="$2" tmp rep out st old new
  tmp="$(mktemp -d)" || return 1       # tmpfs: the tool publishes by hard link, which FAT can't do
  rep="$(python3 -B "$GFL_STRIP" "$src" "$tmp/out.rom" --json 2>/dev/null)" || true
  st="$(jq -r '.status // "error"' <<<"$rep" 2>/dev/null)" || st=""
  case "$st" in
    planned|no-cut-needed) : ;;
    unsupported) rm -rf "$tmp"; jq -c '{status:"unsupported", reason:(.reasons[0] // "")}' <<<"$rep"; return 0 ;;
    *) rm -rf "$tmp"; jq -cn --arg r "$(jq -r '.error // ""' <<<"$rep" 2>/dev/null || true)" '{status:"error", reason:$r}'; return 0 ;;
  esac
  old="$(jq -r '.input_efi_image_end_offsets | max // 0' <<<"$rep")"
  new="$(jq -r '.new_efi_image_end_offsets | max // 0' <<<"$rep")"
  if [ "$new" -ge "$old" ]; then       # already compact (or only a few bytes, which free no 512-byte block)
    rm -rf "$tmp"; jq -cn --argjson r "$((GFL_EFI_LIMIT - old))" '{status:"nothing", room:$r}'; return 0
  fi
  # Don't take the tool's word for its own output.
  if [ "$(file_size "$tmp/out.rom")" != "$(file_size "$src")" ] ||
     ! python3 -B "$GFL_STRIP" "$tmp/out.rom" --check-fit >/dev/null 2>&1 ||
     [ "$(python3 -B "$GFL_STRIP" "$tmp/out.rom" --dry-run --json 2>/dev/null | jq -r .status)" != no-cut-needed ]; then
    rm -rf "$tmp"; echo '{"status":"error","reason":"the stripped image failed its checks and was discarded"}'; return 0
  fi
  if ! out="$(_save_new "$tmp/out.rom" "$outdir/$(basename "${src%.*}")-stripped")"; then
    rm -rf "$tmp"; echo '{"status":"error","reason":"the file could not be saved"}'; return 0
  fi
  rm -rf "$tmp"
  jq -cn --arg o "$out" --argjson f "$((old - new))" --argjson r "$((GFL_EFI_LIMIT - new))" \
    '{status:"stripped", out:$o, freed:$f, room:$r}'
}

# --- add EnableGop -------------------------------------------------------------
# OpenCore's vBiosInsert.sh, unmodified, with Linux builds of the two tools it calls
# (tools/vbiosinsert-linux). Legacy code is stripped first only when space is short.
GFL_VBI="$GFL_ROOT/vendor/vbiosinsert"

vbios_add_enablegop() { # src standard|direct|imac9 outdir -> one JSON line {status: built|refused|error, ...}
  local src="$1" variant="$2" outdir="$3" tmp name driver j in log rc stripped=false end out
  case "$variant" in
    standard) name=EnableGop ;; direct) name=EnableGopDirect ;; imac9) name=EnableGop91 ;; *) return 1 ;;
  esac
  driver="$GFL_VBI/drivers/$name.efi"
  tmp="$(mktemp -d)" || return 1
  cp "$GFL_VBI"/bin/* "$tmp/" && chmod +x "$tmp"/* || { rm -rf "$tmp"; return 1; }   # FAT keeps no exec bits
  j="$(python3 -B "$GFL_LIB/vbios_check.py" inspect "$src" "$tmp/UEFIRomExtract")" || j='{"error":"the firmware could not be read"}'
  if ! jq -e .ok <<<"$j" >/dev/null 2>&1; then
    rm -rf "$tmp"; jq -c '{status:"refused", code, reason:.error}' <<<"$j"; return 0
  fi
  in="$src"
  while :; do
    # -s: the script's 128 KiB limit in decimal — GNU dd reads its default "0x20000" as 0.
    rc=0; log="$(PATH="$tmp:$PATH" bash "$GFL_VBI/vBiosInsert.sh" -a -s "$GFL_EFI_LIMIT" "$in" "$driver" "$tmp/out.rom" 2>&1)" || rc=$?
    printf '%s\n' "$log" | sed 's/^/  vBiosInsert: /' >&2
    case "$log" in *"Not enough space"*) : ;; *) break ;; esac
    if [ "$stripped" = false ]; then
      info "Not enough room for EnableGop — stripping the legacy code first…"
      mkdir -p "$tmp/s"; j="$(vbios_strip "$src" "$tmp/s")"
      if [ "$(jq -r .status <<<"$j")" = stripped ]; then in="$(jq -r .out <<<"$j")"; stripped=true; continue; fi
    fi
    rm -rf "$tmp"
    jq -cn '{status:"refused", code:"no_room", reason:"there isn\u0027t enough room for EnableGop, and the legacy code can\u0027t be stripped any further"}'
    return 0
  done
  # The script reports a failed self-check only in its text, so look for SUCCESS, then check again ourselves.
  if [ "$rc" -ne 0 ] || ! grep -qx 'SUCCESS\.' <<<"$log" ||
     ! end="$(python3 -B "$GFL_LIB/vbios_check.py" verify "$in" "$tmp/out.rom" "$driver" "$tmp/UEFIRomExtract" | jq -r .end)" ||
     [ -z "$end" ] || ! python3 -B "$GFL_STRIP" "$tmp/out.rom" --check-fit >/dev/null 2>&1; then
    rm -rf "$tmp"; echo '{"status":"error","reason":"the new firmware failed its checks and was discarded"}'; return 0
  fi
  if ! out="$(_save_new "$tmp/out.rom" "$outdir/$(basename "${src%.*}")-$name")"; then
    rm -rf "$tmp"; echo '{"status":"error","reason":"the file could not be saved"}'; return 0
  fi
  rm -rf "$tmp"
  jq -cn --arg o "$out" --arg d "$name" --argjson s "$stripped" --argjson r "$((GFL_EFI_LIMIT - end))" \
    '{status:"built", out:$o, driver:$d, stripped:$s, room:$r}'
}
