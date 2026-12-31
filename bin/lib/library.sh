# shellcheck shell=bash
# library.sh — map (iMac model + GPU) to candidate GOP ROMs from the
# IMAC-EFI-BOOT-SCREEN matrix, annotated for safety. Sourced by gopwizard.sh.

GFL_MATRIX="${GFL_MATRIX:-$GFL_ROOT/catalog/imac-boot-screen-matrix.json}"
GFL_INDEX="${GFL_INDEX:-$GFL_ROMS/index.json}"   # optional, from fetch-roms.sh

lib_ok() { command -v jq >/dev/null 2>&1 && [ -r "$GFL_MATRIX" ]; }

# Resolve a matrix rom path ("EG2/foo.rom") to an absolute file in the library.
resolve_rom() { # relfile
  local r="$1" p
  for p in "$GFL_ROMS/$r" "$GFL_ROMS/$(basename "$r")" "$r"; do
    [ -f "$p" ] && { echo "$p"; return 0; }
  done
  return 1
}

# True when dmidecode's model is too coarse to pick a panel (e.g. iMac10,1 covers
# both the A1311 21.5" LVDS and the A1312 27" eDP, which need different ROMs).
model_ambiguous() {
  lib_ok || return 1
  [ "$(jq -r --arg m "${GFL_MAC_MODEL:-}" '.model_rules[$m].ambiguous // false' "$GFL_MATRIX" 2>/dev/null)" = true ]
}

# Concrete sub-variants of the detected model, as tag<TAB>label pairs
# (e.g. iMac10,1-A1311 / iMac10,1-A1312).
model_variant_items() {
  lib_ok || return 1
  jq -r --arg m "${GFL_MAC_MODEL:-}" '
    .model_rules | to_entries[] | select(.key | startswith($m+"-"))
    | [.key, (.value.note // .key)] | @tsv' "$GFL_MATRIX" 2>/dev/null
}

# Method of a specific rom file within a card object.
rom_method_of() { # cardjson file
  jq -r --arg f "$2" '.roms[] | select(.file==$f) | .method' <<<"$1" 2>/dev/null | head -n1
}

# Model profile. Uses GFL_MODEL_KEY when set (the resolved sub-variant), else the
# raw dmidecode model. Sets GFL_PANEL/GFL_DRIVER/GFL_FORBID/GFL_MODEL_NOTE and
# GFL_MODEL_INCH (screen size; "" when unknown, e.g. an unresolved iMac10,1).
model_profile() {
  GFL_PANEL="unknown"; GFL_DRIVER="any"; GFL_FORBID=""; GFL_MODEL_NOTE=""; GFL_MODEL_INCH=""
  lib_ok || return 0
  local m="${GFL_MODEL_KEY:-${GFL_MAC_MODEL:-}}"
  [ -n "$m" ] || return 0
  local row
  row="$(jq -c --arg m "$m" '.model_rules[$m] // empty' "$GFL_MATRIX" 2>/dev/null)"
  [ -n "$row" ] || return 0
  GFL_PANEL="$(jq -r '.panel // "unknown"' <<<"$row")"
  GFL_DRIVER="$(jq -r '.driver // "any"' <<<"$row")"
  GFL_FORBID="$(jq -r '(.forbid_methods // []) | join(",")' <<<"$row")"
  GFL_MODEL_NOTE="$(jq -r '.note // ""' <<<"$row")"
  GFL_MODEL_INCH="$(jq -r '.inch // "" | tostring' <<<"$row")"
}

# Does <card JSON> need the backlight add-on PCB in this model? (27" iMacs only.)
# Echoes yes / maybe (screen size not known yet) / no.
card_backlight_addon() { # card_json
  jq -e '.backlight_addon == true' <<<"$1" >/dev/null 2>&1 || { echo no; return; }
  case "${GFL_MODEL_INCH:-}" in
    27) echo yes ;;
    "") echo maybe ;;
    *)  echo no ;;
  esac
}

# The add-on's explanation and link, from the matrix.
backlight_addon_info() { # -> "note<TAB>url"
  jq -r '(.backlight_addon // {}) | [(.note // ""), (.url // "")] | join("\t")' "$GFL_MATRIX" 2>/dev/null
}

# Find matrix cards for a detected GPU: device-id matches first, then name-glob
# matches, deduped. One compact JSON object per line (may be several — e.g. the
# shared Ellesmere 67df matches both RX470 and RX480, so the caller disambiguates).
matrix_find_cards() { # deviceid gpu_name
  lib_ok || return 1
  {
    [ -n "$1" ] && jq -c --arg d "$1" '
      .cards[] | select((.match.device // []) | map(ascii_downcase) | index($d|ascii_downcase))' \
      "$GFL_MATRIX" 2>/dev/null
    jq -c --arg n "$2" '
      ($n|ascii_downcase|gsub(" ";"")) as $nn
      | .cards[] | select((.match.name_globs // [])
        | map(. as $g | $nn | contains($g|ascii_downcase|gsub(" ";""))) | any)' \
      "$GFL_MATRIX" 2>/dev/null
  } | awk 'NF && !seen[$0]++'
}

# Suitability marker for one rom given the current model profile.
#   ✓ good   · usable, but not the pick   ⚠ caution   ✗ will not work
# romdev is the PCI id a rom is built for, when the card comes with more than one;
# gpudev is the installed card's. picker=true: an EG2 rom with its helper drivers inside.
_rom_marker() { # method panel [picker] [romdev] [gpudev]
  local method="$1" rpanel="$2" picker="${3:-}" romdev="${4:-}" gpudev="${5:-}"
  # forbidden method on this model (e.g. eg2 on iMac10,1 A1312)
  case ",$GFL_FORBID," in *",$method,"*) echo "✗ ${method^^} broken on this model"; return;; esac
  if [ -n "$romdev" ] && [ -n "$gpudev" ] && [ "${romdev,,}" != "${gpudev,,}" ]; then
    echo "⚠ Made for PCI ID $romdev, this card is $gpudev"; return; fi
  # iMac9,1 needs eg91
  if [ "$GFL_DRIVER" = eg91 ] && [ "$method" != eg91 ]; then echo "⚠ iMac9,1 wants EnableGop91"; return; fi
  if [ "$method" = eg91 ] && [ "$GFL_DRIVER" != eg91 ]; then echo "· EnableGop91 (only needed on iMac9,1)"; return; fi
  # panel mismatch: eDP and LVDS firmware are not interchangeable
  if [ "$rpanel" = lvds ] && [ "$GFL_PANEL" = edp ]; then echo "· LVDS variant (eDP model — not needed)"; return; fi
  if [ "$rpanel" != lvds ] && [ "$GFL_PANEL" = lvds ]; then echo "⚠ eDP version — this iMac has an LVDS display"; return; fi
  # only EnableGop firmware shows the Mac boot picker by itself
  case "$method" in
    gop) echo "· No boot picker by itself (needs OpenCore)"; return;;
    eg2) [ "$picker" = true ] || { echo "· No boot picker by itself (needs CoreEG2)"; return; };;
    uga) echo "· Boot screen on HDMI only"; return;;
  esac
  echo "✓ suitable"
}

# Sort key for a rom, best first: firmware that shows the boot picker, then the rest.
_rom_rank() { # method marker
  local rank=5
  case "$1" in eg|eg91) rank=0;; eg2) rank=1;; gop) rank=2;; uga) rank=3;; esac
  case "$2" in ✗*) rank=$((rank+30));; ⚠*) rank=$((rank+20));; ·*) rank=$((rank+10));; esac
  # firmware for the other display type or model goes below everything that fits
  case "$2" in "· LVDS"*|"· EnableGop91"*) rank=$((rank+5));; esac
  echo "$rank"
}

# Emit whiptail menu pairs (tag=relfile, item=label) for a card's roms,
# ranked best-first for the current model. Only lists roms present in the library.
card_menu_items() { # cardjson [gpu_device]  -> prints: <relfile>\n<label>\n ... (pairs)
  local card="$1"
  local lvds; lvds="$(jq -r '.lvds // "unknown"' <<<"$card")"
  jq -r '.roms[] | [.file, (.method//""), (.panel//""), (.mem//""), (.vram//""), (.note//""), (.picker//""|tostring), (.device//"")] | join("\u001f")' <<<"$card" |
  while IFS=$'\x1f' read -r file method panel mem vram note picker romdev; do
    local abs; abs="$(resolve_rom "$file" || true)"
    [ -n "$abs" ] || continue                        # skip roms not fetched
    local marker; marker="$(_rom_marker "$method" "$panel" "$picker" "$romdev" "${2:-}")"
    local rank; rank="$(_rom_rank "$method" "$marker")"
    local extra=""
    [ -n "$mem" ]  && extra+=" mem:$mem"
    [ -n "$vram" ] && extra+=" vram:$vram"
    [ -n "$panel" ] && extra+=" $panel"
    [ -n "$note" ] && extra+=" ($note)"
    printf '%d\t%s\t%s\n' "$rank" "$file" "[${method^^}]$extra  $marker"
  done | sort -n | cut -f2-
}

# Full library browse (every rom on disk), for expert/manual selection.
library_all_items() { # -> pairs relfile / label
  [ -d "$GFL_ROMS" ] || return 1
  ( cd "$GFL_ROMS" && find . -type f -iname '*.rom' | sed 's#^\./##' | sort ) |
  while IFS= read -r f; do printf '%s\t%s\n' "$f" "$f"; done
}
