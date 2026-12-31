#!/usr/bin/env bash
# fetch-roms.sh — pull the whole IMAC-EFI-BOOT-SCREEN vBIOS library into roms/.
#
# Downloads Ausdauersportler/IMAC-EFI-BOOT-SCREEN (GPL-3.0), unzips the packed
# ROMs, and lays them out under roms/<METHOD>/ so install-to-usb.sh bakes the
# full library onto the boot disk. Also generates roms/index.json by reading the
# PCI device id straight out of each vBIOS (no guessing), and copies upstream's
# vbios-strip utility to vendor/vbios-strip/ (run as a separate program by the app).
#
# Run on a networked machine before building the USB. These blobs are GPL-3.0
# and stay vendored (not committed to this MIT repo) — the upstream LICENSE is
# copied to roms/UPSTREAM-LICENSE.
set -Eeuo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR="$HERE/vendor/imac-efi-boot-screen"
ROMS="$HERE/roms"
REPO="${IMAC_ROMS_REPO:-https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN.git}"
REF="${IMAC_ROMS_REF:-main}"

# Which upstream folders hold flashable/reference ROMs.
METHODS=(GOP EG EG2 UGA LVDS ORIG Apple)
# Since Dec 2026 upstream keeps the EnableGop ROMs in EnableGop/<iMac model>/ instead of
# EG/. File names are unique across those folders, so they still land flat in roms/EG/.
src_dirs() { # method -> existing upstream folders
  local d
  if [ "$1" = EG ]; then set -- EG EnableGop; fi
  for d in "$@"; do if [ -d "$VENDOR/$d" ]; then printf '%s\n' "$VENDOR/$d"; fi; done
}

say() { printf '» %s\n' "$*"; }

# 1. get the source
if [ -d "$VENDOR/.git" ]; then
  say "updating IMAC-EFI-BOOT-SCREEN …"
  git -C "$VENDOR" fetch --depth 1 origin "$REF" && git -C "$VENDOR" checkout -q FETCH_HEAD
else
  say "cloning IMAC-EFI-BOOT-SCREEN ($REF) …"
  git clone --depth 1 --branch "$REF" "$REPO" "$VENDOR"
fi

# 2. copy + unzip into roms/<METHOD>/
mkdir -p "$ROMS"
cp -f "$VENDOR/LICENSE" "$ROMS/UPSTREAM-LICENSE" 2>/dev/null || true
cat > "$ROMS/UPSTREAM-NOTICE.txt" <<EOF
vBIOS ROMs in this folder come from:
  https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN  (GPL-3.0)
They are redistributed under the GPL-3.0 (see UPSTREAM-LICENSE), separate from
GopForge-Live's own MIT license. Fetched $(date -u +%Y-%m-%dT%H:%MZ) at ref $REF.
Folders: GOP (GOP only), EG (GOP + EnableGop), EG2 (Apple EG2), UGA (legacy),
LVDS (LVDS-panel GOP), ORIG (untouched dumps), Apple (original Apple cards).
EOF

for m in "${METHODS[@]}"; do
  mapfile -t dirs < <(src_dirs "$m")
  [ "${#dirs[@]}" -gt 0 ] || { echo "✗ upstream has no $m folder any more — update METHODS/src_dirs in $0" >&2; exit 1; }
  mkdir -p "$ROMS/$m"
  # loose .rom ("._*" are macOS metadata, not firmware)
  find "${dirs[@]}" -type f -iname '*.rom' ! -name '._*' -exec cp -f {} "$ROMS/$m/" \;
  # zipped .rom.zip -> extract the .rom inside
  while IFS= read -r z; do
    unzip -o -j -q "$z" '*.rom' -d "$ROMS/$m/" || { echo "✗ couldn't unpack $z" >&2; exit 1; }
  done < <(find "${dirs[@]}" -type f -iname '*.rom.zip' ! -name '._*')
  find "$ROMS/$m" -type f -name '._*' -delete          # the zips carry __MACOSX/._* entries
  say "$m: $(find "$ROMS/$m" -type f -iname '*.rom' | wc -l | tr -d ' ') roms"
done

# Everything the catalog recommends must really be there: a renamed upstream file would
# otherwise just disappear from the app.
if command -v python3 >/dev/null 2>&1; then
  python3 - "$HERE/catalog/imac-boot-screen-matrix.json" "$ROMS" <<'PY'
import json, os, sys
cards = json.load(open(sys.argv[1], encoding="utf-8"))["cards"]
missing = sorted({r["file"] for c in cards for r in c["roms"] if not os.path.isfile(os.path.join(sys.argv[2], r["file"]))})
if missing:
    sys.exit("✗ in the catalog but not in the library (renamed upstream?):\n  " + "\n  ".join(missing))
PY
fi

# The library ships exactly as published: no changed, missing or extra firmware.
if command -v python3 >/dev/null 2>&1; then python3 -B "$HERE/tools/check-roms.py" "$ROMS" "$VENDOR" || exit 1; fi

# 3. upstream's legacy-code stripper, unmodified, once its own tests pass
STRIP_SRC="$VENDOR/Tools/vbios-strip"; STRIP="$HERE/vendor/vbios-strip"
[ -f "$STRIP_SRC/cli.py" ] || { echo "✗ upstream has no Tools/vbios-strip any more — update $0" >&2; exit 1; }
if command -v python3 >/dev/null 2>&1; then
  out="$(cd "$STRIP_SRC" && python3 -B -m unittest discover -s tests 2>&1)" ||
    { printf '%s\n' "$out" >&2; echo "✗ upstream's vbios-strip fails its own tests" >&2; exit 1; }
fi
rm -rf "$STRIP"; mkdir -p "$STRIP"
cp "$STRIP_SRC"/*.py "$STRIP_SRC"/*.md "$STRIP/"
cp "$VENDOR/LICENSE" "$STRIP/LICENSE"
cat > "$STRIP/NOTICE.txt" <<EOF
Unmodified copy of Tools/vbios-strip from
  https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN  (GPL-3.0, see LICENSE)
commit $(git -C "$VENDOR" rev-parse HEAD). GopForge-Live runs it as a separate program.
EOF
say "vbios-strip: tests pass, copied to vendor/vbios-strip"

# 4. build index.json (device id read from each ROM's PCIR)
say "indexing device ids from ROM binaries …"
if command -v python3 >/dev/null 2>&1; then
  python3 - "$ROMS" > "$ROMS/index.json" <<'PY'
import sys, os, json, hashlib
root = sys.argv[1]
def pcir_ids(data):
    # scan every PCIR structure; return list of (vendor,device) hex
    out=[]; i=0
    while True:
        i=data.find(b'PCIR', i)
        if i<0: break
        if i+8<=len(data):
            ven=int.from_bytes(data[i+4:i+6],'little')
            dev=int.from_bytes(data[i+6:i+8],'little')
            out.append(("%04x"%ven, "%04x"%dev))
        i+=4
    return out
entries=[]
for dirpath,_,files in os.walk(root):
    for f in files:
        if not f.lower().endswith('.rom'): continue
        p=os.path.join(dirpath,f)
        try: data=open(p,'rb').read()
        except OSError: continue
        rel=os.path.relpath(p,root).replace('\\','/')
        ids=pcir_ids(data)
        gpu=[(v,d) for (v,d) in ids if v in ('1002','10de')]
        entries.append({
          "file": rel,
          "method": rel.split('/')[0],
          "size": len(data),
          "sha256": hashlib.sha256(data).hexdigest(),
          "vendor": (gpu[0][0] if gpu else (ids[0][0] if ids else "")),
          "device": (gpu[0][1] if gpu else (ids[0][1] if ids else "")),
          "all_ids": ["%s:%s"%(v,d) for (v,d) in ids],
        })
entries.sort(key=lambda e:e["file"])
json.dump({"generated":"pcir-scan","count":len(entries),"roms":entries}, sys.stdout, indent=2)
PY
  say "index.json: $(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["count"])' "$ROMS/index.json") roms"
else
  say "python3 not found — skipping index.json (name-based matching still works)"
fi

echo "✓ ROM library ready under $ROMS/"
