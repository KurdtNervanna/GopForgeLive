#!/usr/bin/env bash
# install-to-usb.sh — copy GopForge-Live onto an existing GRML-FLASH USB.
#
# This is the fast iteration path: instead of rebuilding a live image, drop the
# whole bundle onto the mounted GRML-FLASH persistence/data partition and run
# bin/gopwizard.sh from there inside the booted live environment.
#
# Usage: ./tools/install-to-usb.sh /path/to/mounted/usb
set -Eeuo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${1:-}"
[ -n "$DEST" ] || { echo "usage: $0 /path/to/mounted/usb"; exit 2; }
[ -d "$DEST" ] || { echo "not a directory: $DEST"; exit 2; }

TARGET="$DEST/gopforge-live"
echo "» installing GopForge-Live to $TARGET"
mkdir -p "$TARGET"

# Copy the runnable parts. roms/ is the unpacked vBIOS library (from
# tools/fetch-roms.sh); vendor/gopforge is needed at runtime for the BootROM
# path. The bulky vendor/imac-efi-boot-screen source clone is NOT copied — its
# ROMs already live under roms/.
for d in bin catalog docs roms gui; do
  [ -e "$HERE/$d" ] || continue
  cp -a "$HERE/$d" "$TARGET/"
done
cp -a "$HERE/README.md" "$TARGET/" 2>/dev/null || true
if [ -d "$HERE/vendor/gopforge" ]; then
  mkdir -p "$TARGET/vendor"; cp -a "$HERE/vendor/gopforge" "$TARGET/vendor/"
  # not needed on the USB: git metadata, and the macOS-only DXEInject (Linux build below)
  rm -rf "$TARGET/vendor/gopforge/.git" "$TARGET/vendor/gopforge/tools/DXEInject" "$TARGET/vendor/gopforge/tools/.dxeinject.sha256"
fi
cp -a "$HERE/THIRD-PARTY.md" "$TARGET/" 2>/dev/null || true
# Ausdauersportler's vbios-strip (GPL-3.0, separate program)
if [ -f "$HERE/vendor/vbios-strip/cli.py" ]; then
  mkdir -p "$TARGET/vendor"; cp -a "$HERE/vendor/vbios-strip" "$TARGET/vendor/"
else
  echo "! vendor/vbios-strip missing — stripping graphics firmware will be unavailable (tools/fetch-roms.sh)"
fi
# OpenCore's vBiosInsert.sh + its Linux tools (staged off FAT at run time)
if [ -f "$HERE/vendor/vbiosinsert/vBiosInsert.sh" ]; then
  mkdir -p "$TARGET/vendor"; cp -a "$HERE/vendor/vbiosinsert" "$TARGET/vendor/"
else
  echo "! vendor/vbiosinsert missing — adding EnableGop to graphics firmware will be unavailable (tools/vbiosinsert-linux/build.sh)"
fi
# Linux DXEInject (staged off FAT at run time, since FAT keeps no exec bits)
if [ -f "$HERE/vendor/dxeinject-linux/dxeinject.bin" ]; then
  mkdir -p "$TARGET/vendor"; cp -a "$HERE/vendor/dxeinject-linux" "$TARGET/vendor/"
else
  echo "! vendor/dxeinject-linux missing — Boot ROM patching will be unavailable (sudo tools/dxeinject-linux/build.sh)"
fi

roms_n=$(find "$TARGET/roms" -type f -iname '*.rom' 2>/dev/null | wc -l | tr -d ' ')
echo "» bundled $roms_n vBIOS ROMs"
[ "$roms_n" -gt 0 ] || echo "! roms/ is empty — run ./tools/fetch-roms.sh before installing."

# Ensure scripts are executable + LF (FAT keeps no exec bit, so also provide a
# launcher that calls bash explicitly).
chmod +x "$TARGET/bin/gopwizard.sh" 2>/dev/null || true
cat > "$TARGET/run.sh" <<'EOF'
#!/usr/bin/env bash
# Launcher for FAT media where the exec bit is lost.
cd "$(dirname "$0")"
exec sudo bash bin/gopwizard.sh "$@"
EOF
chmod +x "$TARGET/run.sh" 2>/dev/null || true

echo "✓ installed. Inside the booted GRML-FLASH environment run:"
echo "    cd <this-partition>/gopforge-live && sudo bash bin/gopwizard.sh"
