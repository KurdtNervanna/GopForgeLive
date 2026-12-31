#!/usr/bin/env bash
# remaster-image.sh — bake GopForge-Live into a GRML-FLASH image, producing a
# single all-in-one bootable file that auto-launches the wizard on boot.
#
#   sudo ./tools/remaster-image.sh --img <grml-flash.img> [--out <out.img>]
#                                  [--grow-mb N] [--comp gzip|zstd|xz]
#                                  [--keyboard us|de|keep]  (default us)
#   # advanced / testing (no root): build just the module into a mounted live/ dir
#   ./tools/remaster-image.sh --build-module-only <path/to/live>
#
# HOW IT WORKS (non-destructive to the base squashfs):
#   GRML uses live-boot, which stacks EVERY squashfs found in the medium's live/
#   directory as an overlay. So instead of resquashing the multi-GB base, we build
#   ONE small additive module (zz-gopforge.squashfs) that adds:
#       /opt/gopforge-live/...            the wizard + ROM library + gopforge
#       /opt/gopforge-live/bin/jq         a static jq (matrix matching)
#       a systemd service + getty override that launches the wizard on tty1
#   and drop it into live/. The base image's partition table and Mac/PC boot code
#   are left untouched, which is what keeps it booting on a cMP/iMac.
#
# Prereqrequisites (Linux, root): losetup, mksquashfs (squashfs-tools), rsync,
# blkid, and a prepared checkout (run tools/fetch-vendor.sh + tools/fetch-roms.sh
# first). Verified with GRML-FLASH v2.0.0 in QEMU and on a real Mac Pro 5,1 and
# iMac12,2; other GRML builds may need tuning — see docs/REMASTER.md.
set -Eeuo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
IMG=""; OUT=""; GROW_MB=""; COMP="gzip"; MODULE_ONLY=0; LIVEDIR_ARG=""; KEYBOARD="us"
JQ_URL="${JQ_URL:-https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-amd64}"
while [ $# -gt 0 ]; do
  case "$1" in
    --img)   IMG="$2"; shift 2;;
    --out)   OUT="$2"; shift 2;;
    --grow-mb) GROW_MB="$2"; shift 2;;
    --comp)  COMP="$2"; shift 2;;
    --build-module-only) MODULE_ONLY=1; LIVEDIR_ARG="$2"; shift 2;;
    --keyboard) KEYBOARD="$2"; shift 2;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
    *) echo "unknown arg: $1"; exit 2;;
  esac
done

die(){ echo "✗ $*" >&2; exit 1; }

# A loop device's partition node (e.g. /dev/loop0p1). udev can take a while to
# create it (CI runners, containers); if it never does, make it from sysfs.
gfl_part_node() { # loopdev partno -> path
  local l="$1" n="$2" b p i maj min
  b="$(basename "$l")"; p="${l}p${n}"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -b "$p" ] && { echo "$p"; return 0; }
    command -v udevadm >/dev/null 2>&1 && udevadm settle -t 2 2>/dev/null
    partprobe "$l" 2>/dev/null || partx -u "$l" 2>/dev/null || true
    sleep 1
  done
  if [ -r "/sys/block/$b/${b}p$n/dev" ]; then
    IFS=: read -r maj min <"/sys/block/$b/${b}p$n/dev"
    mknod "$p" b "$maj" "$min" 2>/dev/null && { echo "$p"; return 0; }
  fi
  return 1
}
say(){ printf '\033[36m» %s\033[0m\n' "$*"; }
ok(){  printf '\033[32m✓ %s\033[0m\n' "$*"; }

# Patch every live-boot kernel line on the medium (GRUB for EFI/Mac boot, and
# syslinux for BIOS): add iomem=relaxed so `flashrom --programmer internal` can
# map the chipset/SPI registers (modern kernels block it -> "/dev/mem mmap failed:
# Operation not permitted"), and set the console keymap (GRML-FLASH ships
# keyboard=de). Idempotent; skips macOS "._" metadata files.
gfl_patch_bootcfg() { # fat_root
  local root="$1" f n=0
  for f in "$root"/boot/grub/*.cfg "$root"/boot/syslinux/*.cfg; do
    [ -f "$f" ] || continue
    case "$(basename "$f")" in ._*) continue;; esac
    grep -q 'boot=live' "$f" || continue
    sed -i -E '/boot=live/{ /iomem=relaxed/! s/[[:space:]]*$/ iomem=relaxed/ }' "$f"
    if [ "$KEYBOARD" != keep ]; then
      sed -i -E "/boot=live/ s/keyboard=[a-z]+/keyboard=${KEYBOARD}/" "$f"
    fi
    n=$((n+1))
  done
  ok "boot config: iomem=relaxed + keyboard=${KEYBOARD} on $n file(s)"
}

# Assemble the additive module tree and squash it into $LIVEDIR. Uses globals
# REPO / LIVEDIR / COMP / JQ_URL. Root-independent — safe to test standalone via
# --build-module-only against a plain directory.
gfl_build_module() {
  MODROOT="$(mktemp -d)"
  say "assembling additive module"
  install -d "$MODROOT/opt/gopforge-live"
  # No Python caches: they're machine-specific and embed the build machine's paths.
  for d in bin catalog docs roms gui; do
    rsync -a --exclude '__pycache__' --exclude '*.pyc' "$REPO/$d" "$MODROOT/opt/gopforge-live/"
  done
  install -d "$MODROOT/opt/gopforge-live/vendor"
  # dosdude1's macOS DXEInject is not redistributed (and can't run here — the Linux
  # build below replaces it); GopForge's git metadata isn't needed either.
  rsync -a --exclude '.git' --exclude 'tools/DXEInject' --exclude 'tools/.dxeinject.sha256' \
    "$REPO/vendor/gopforge" "$MODROOT/opt/gopforge-live/vendor/"
  rsync -a "$REPO/THIRD-PARTY.md" "$MODROOT/opt/gopforge-live/" 2>/dev/null || true
  # Ausdauersportler's vbios-strip (GPL-3.0, separate program) — tools/fetch-roms.sh
  if [ -f "$REPO/vendor/vbios-strip/cli.py" ]; then
    rsync -a --exclude '__pycache__' --exclude '*.pyc' "$REPO/vendor/vbios-strip" "$MODROOT/opt/gopforge-live/vendor/"
  else
    echo "! vendor/vbios-strip missing — stripping graphics firmware will be unavailable (run tools/fetch-roms.sh)"
  fi
  # OpenCore's vBiosInsert.sh + its Linux tools — tools/vbiosinsert-linux/build.sh
  if [ -f "$REPO/vendor/vbiosinsert/vBiosInsert.sh" ]; then
    rsync -a "$REPO/vendor/vbiosinsert" "$MODROOT/opt/gopforge-live/vendor/"
  else
    echo "! vendor/vbiosinsert missing — adding EnableGop to graphics firmware will be unavailable (run tools/vbiosinsert-linux/build.sh)"
  fi
  # Linux DXEInject (the macOS one can't run here) — tools/dxeinject-linux/build.sh
  if [ -f "$REPO/vendor/dxeinject-linux/dxeinject.bin" ]; then
    rsync -a "$REPO/vendor/dxeinject-linux" "$MODROOT/opt/gopforge-live/vendor/"
    chmod +x "$MODROOT/opt/gopforge-live/vendor/dxeinject-linux/dxeinject" \
             "$MODROOT/opt/gopforge-live/vendor/dxeinject-linux/dxeinject.bin"
  else
    echo "! vendor/dxeinject-linux missing — Boot ROM patching will be unavailable (run tools/dxeinject-linux/build.sh)"
  fi
  rsync -a "$REPO/README.md" "$MODROOT/opt/gopforge-live/" 2>/dev/null || true

  # static jq for reliable matrix matching
  if command -v curl >/dev/null 2>&1; then
    say "fetching static jq for the image"
    curl -fsSL -o "$MODROOT/opt/gopforge-live/bin/jq" "$JQ_URL" && chmod +x "$MODROOT/opt/gopforge-live/bin/jq" \
      || echo "! jq fetch failed — image will fall back to name-based matching"
  fi
  chmod +x "$MODROOT/opt/gopforge-live/bin/"*.sh "$MODROOT/opt/gopforge-live/bin/gfl-api" "$MODROOT/opt/gopforge-live/gui/session.sh" 2>/dev/null || true

  # autostart: a systemd service that runs the wizard on tty1, plus a getty
  # override so it owns the console.
  install -d "$MODROOT/etc/systemd/system" \
            "$MODROOT/etc/systemd/system/grml-boot.target.wants" \
            "$MODROOT/etc/systemd/system/multi-user.target.wants" \
            "$MODROOT/etc/systemd/system/getty@tty1.service.d"
  cat > "$MODROOT/etc/systemd/system/gopforge.service" <<'UNIT'
[Unit]
Description=GopForge-Live wizard (auto-launch on tty1)
After=grml-boot.target multi-user.target
Conflicts=getty@tty1.service

[Service]
Type=idle
# systemd services get no TERM/HOME; whiptail needs TERM, and set -u needs HOME.
Environment=TERM=linux HOME=/root
ExecStart=/opt/gopforge-live/bin/autostart.sh
StandardInput=tty-force
StandardOutput=tty
StandardError=journal
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
Restart=no

[Install]
WantedBy=grml-boot.target multi-user.target
UNIT
  # GRML's default target is grml-boot.target (NOT multi-user.target), so enable
  # under both — grml-boot.target for GRML, multi-user.target for other live-boots.
  ln -sf ../gopforge.service "$MODROOT/etc/systemd/system/grml-boot.target.wants/gopforge.service"
  ln -sf ../gopforge.service "$MODROOT/etc/systemd/system/multi-user.target.wants/gopforge.service"
  cat > "$MODROOT/etc/systemd/system/getty@tty1.service.d/override.conf" <<'OVR'
# Disabled: GopForge-Live owns tty1 (see gopforge.service).
[Unit]
ConditionPathExists=/opt/gopforge-live/DISABLED-BY-DEFAULT-NEVER
OVR

  local MOD="$LIVEDIR/zz-gopforge.squashfs"
  say "building $MOD (comp=$COMP)"
  rm -f "$MOD"
  mksquashfs "$MODROOT" "$MOD" -noappend -comp "$COMP" -no-progress >/dev/null \
    || die "mksquashfs failed (disk full? try --grow-mb)"
  ok "module: $(du -h "$MOD" | cut -f1)"

  # If live-boot uses an explicit module list (filesystem.module or any *.module),
  # append ours so it is included. The glob covers filesystem.module too.
  local lst
  for lst in "$LIVEDIR"/*.module; do
    [ -f "$lst" ] || continue
    grep -q 'zz-gopforge.squashfs' "$lst" || echo "zz-gopforge.squashfs" >> "$lst"
    ok "registered module in $(basename "$lst")"
  done
  rm -rf "$MODROOT"; MODROOT=""
}

# Common preflight (both modes need these).
for t in mksquashfs rsync; do command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"; done
[ -d "$REPO/vendor/gopforge" ] || die "vendor/gopforge missing — run tools/fetch-vendor.sh"
[ -n "$(find "$REPO/roms" -name '*.rom' 2>/dev/null | head -n1)" ] || die "roms/ empty — run tools/fetch-roms.sh"

# --- test/advanced mode: build the module against a plain live dir, no root ---
if [ "$MODULE_ONLY" = 1 ]; then
  [ -d "$LIVEDIR_ARG" ] || die "--build-module-only needs an existing live/ directory"
  LIVEDIR="$LIVEDIR_ARG"
  gfl_build_module
  ok "module built into $LIVEDIR"
  if command -v unsquashfs >/dev/null 2>&1; then
    say "module contents (top of tree):"
    unsquashfs -l "$LIVEDIR/zz-gopforge.squashfs" 2>/dev/null | grep -E '/(opt/gopforge-live|etc/systemd)($|/[^/]*$)' | head -20
  fi
  exit 0
fi

# --- full image remaster (needs root) ---
[ "$(id -u)" = 0 ] || die "run as root (sudo)."
[ -n "$IMG" ] && [ -f "$IMG" ] || die "usage: sudo $0 --img <grml-flash.img|.dmg> [--out out.img]"
for t in losetup blkid mount umount; do command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"; done

# GRML-FLASH ships a compressed .dmg; losetup needs a raw .img. Convert if needed.
case "$IMG" in
  *.dmg)
    command -v dmg2img >/dev/null 2>&1 \
      || die "input is a compressed .dmg — install a converter (sudo apt-get install -y dmg2img) or pass a raw .img"
    raw="${IMG%.dmg}.img"
    if [ ! -s "$raw" ]; then say "converting .dmg → raw .img (dmg2img)"; dmg2img -i "$IMG" -o "$raw" || die "dmg2img failed"; fi
    IMG="$raw"; ok "using raw image $IMG" ;;
esac

OUT="${OUT:-${IMG%.img}-gopforge.img}"
say "copying base image → $OUT"
cp --reflink=auto -f "$IMG" "$OUT"

# Grow the FAT partition so the module fits. GRML-FLASH images ship packed full,
# so by default we auto-grow by (bundle size + margin). --grow-mb N overrides,
# --grow-mb 0 skips growing. This enlarges the file, extends the GPT partition to
# the new end, and resizes the FAT filesystem (needs sgdisk + fatresize).
if [ -z "$GROW_MB" ]; then
  need_mb="$(du -smc "$REPO/roms" "$REPO/bin" "$REPO/catalog" "$REPO/docs" "$REPO/vendor/gopforge" 2>/dev/null | awk 'END{print $1}')"
  GROW_MB=$(( ${need_mb:-120} + 80 ))
fi
if [ "$GROW_MB" -gt 0 ]; then
  command -v sgdisk    >/dev/null 2>&1 || die "growing needs sgdisk (gdisk package)"
  command -v fatresize >/dev/null 2>&1 || die "growing the FAT needs 'fatresize' (sudo apt-get install -y fatresize) — or pass --grow-mb 0"
  say "growing image + FAT partition by ${GROW_MB} MiB"
  truncate -s "+${GROW_MB}M" "$OUT"
  sgdisk -e "$OUT" >/dev/null 2>&1                       # relocate backup GPT to new end
  pstart="$(sgdisk -i 1 "$OUT" 2>/dev/null | awk -F'[ :]+' '/First sector/{print $3}')"
  [ -n "$pstart" ] || die "could not read partition 1 start for resize"
  sgdisk -d 1 -n "1:${pstart}:0" -t 1:0700 "$OUT" >/dev/null 2>&1   # extend part 1 to the end
  gl="$(losetup -fP --show "$OUT")"
  # Never fall back to the whole loop device: fatresize on a whole disk aborts
  # ("buffer overflow detected") — seen on GitHub runners, where udev is slow.
  gp="$(gfl_part_node "$gl" 1)" || { losetup -d "$gl" 2>/dev/null
    die "no partition device appeared for $gl (udev). Try again, or check that loop partitions are supported here."; }
  # target size = partition size minus a small slack, in bytes
  psz="$(sgdisk -i 1 "$OUT" 2>/dev/null | awk -F'[ :]+' '/Partition size/{print $3}')"
  bytes=$(( (${psz:-0} - 2048) * 512 ))
  ferr=""
  if   fatresize -s max      "$gp" 2>/tmp/gfl_fatresize.err; then :
  elif [ "$bytes" -gt 0 ] && fatresize -s "$bytes" "$gp" 2>>/tmp/gfl_fatresize.err; then :
  else
    ferr="$(cat /tmp/gfl_fatresize.err 2>/dev/null)"
    losetup -d "$gl" 2>/dev/null
    die "fatresize failed on $gp (target ${bytes} bytes).
     fatresize said:
$ferr
     Workarounds: pass --grow-mb 0 and use the simpler build-image.sh /
     install-to-usb path instead, or resize the FAT manually."
  fi
  losetup -d "$gl" 2>/dev/null
  ok "FAT partition grown"
fi

cleanup() {
  set +e
  [ -n "${LIVE_MNT:-}" ] && { umount "$LIVE_MNT" 2>/dev/null; rmdir "$LIVE_MNT" 2>/dev/null; }
  [ -n "${LOOP:-}" ] && losetup -d "$LOOP" 2>/dev/null
  # detach any other loop devices backing OUT (e.g. from the offset-mount fallback)
  [ -n "${OUT:-}" ] && losetup -j "$OUT" 2>/dev/null | cut -d: -f1 | xargs -r -n1 losetup -d 2>/dev/null
  [ -n "${MODROOT:-}" ] && rm -rf "$MODROOT" 2>/dev/null
}
trap cleanup EXIT

say "attaching loop device"
LOOP="$(losetup -fP --show "$OUT")" || die "losetup failed"
ok "loop: $LOOP"
sleep 1

# Locate the FAT partition that holds the base squashfs and set LIVEDIR to the
# directory that CONTAINS it (GRML nests it, e.g. live/grml64-full/*.squashfs —
# not directly under live/). Try partition device nodes first, then fall back to
# an offset mount (WSL sometimes does not create loopNpN nodes).
LIVE_MNT="$(mktemp -d)"; LIVEDIR=""; PART=""; SQ=""
gfl_part_node "$LOOP" 1 >/dev/null || true          # give udev time to create loopNp1
_scan_mounted() { SQ="$(find "$LIVE_MNT" -maxdepth 4 -type f -name '*.squashfs' 2>/dev/null | head -n1)"; [ -n "$SQ" ]; }

for p in "${LOOP}"p*; do
  [ -b "$p" ] || continue
  if mount -o rw "$p" "$LIVE_MNT" 2>/dev/null || mount "$p" "$LIVE_MNT" 2>/dev/null; then
    if _scan_mounted; then LIVEDIR="$(dirname "$SQ")"; PART="$p"; break; fi
    umount "$LIVE_MNT" 2>/dev/null
  fi
done

if [ -z "$LIVEDIR" ]; then
  # offset-mount fallback: first partition start from the GPT
  pstart="$(sgdisk -p "$OUT" 2>/dev/null | awk '/^ *[0-9]+ +[0-9]+/{print $2; exit}')"
  poff=$(( ${pstart:-2048} * 512 ))
  if mount -o rw,offset="$poff" "$OUT" "$LIVE_MNT" 2>/dev/null || mount -o offset="$poff" "$OUT" "$LIVE_MNT" 2>/dev/null; then
    if _scan_mounted; then LIVEDIR="$(dirname "$SQ")"; PART="offset $poff"; fi
  fi
fi

[ -n "$LIVEDIR" ] || die "could not find a *.squashfs on any partition of the image"
ok "live dir: ${LIVEDIR#$LIVE_MNT}  ($PART, base $(basename "$SQ"))"

# --- boot config + additive module -------------------------------------------
gfl_patch_bootcfg "$LIVE_MNT"
gfl_build_module

sync
say "detaching"
umount "$LIVE_MNT"; rmdir "$LIVE_MNT"; LIVE_MNT=""
losetup -d "$LOOP"; LOOP=""
rm -rf "$MODROOT"; MODROOT=""
trap - EXIT

ok "remastered image ready: $OUT"
cat <<EOF

Write it to a USB with any of the flash-usb writers (or Etcher/Rufus), e.g.:
  sudo ./flash-usb/write-image-linux.sh "$OUT" /dev/sdX --no-install

On boot the wizard should come up on tty1 automatically. If it doesn't (live-boot
module inclusion / tty ownership varies by GRML build), fall back to a shell:
  sudo bash /run/live/medium/live/../opt/gopforge-live/bin/gopwizard.sh
See docs/REMASTER.md for tuning notes.
EOF
