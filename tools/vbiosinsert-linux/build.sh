#!/usr/bin/env bash
# build.sh — put OpenCore's vBiosInsert.sh into vendor/vbiosinsert/, with everything it
# needs to run on the live system:
#   vBiosInsert.sh, drivers/*.efi   unmodified, from OpenCorePkg (BSD-3-Clause)
#   bin/EfiRom                      built from EDK2 BaseTools (BSD-2-Clause-Patent)
#   bin/UEFIRomExtract              UEFIRomExtract.c here (MIT) on EDK2's decompressor
#   bin/stat                        translates the script's BSD `stat -f%z`
#   drivers/EnableGop91.efi         the iMac9,1 build, taken out of an upstream ROM
# The binaries are static, so they run on any x86-64 Linux.
#
# Needs: git, gcc, make, and roms/ (tools/fetch-roms.sh).  No root.
set -Eeuo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$HERE/tools/vbiosinsert-linux"
OUT="$HERE/vendor/vbiosinsert"
OC_REPO="https://github.com/acidanthera/OpenCorePkg.git"
OC_COMMIT="f88f1704b6690ee544f0182ebfc9a957895f1b5d"
EDK2_REPO="https://github.com/tianocore/edk2.git"
EDK2_COMMIT="b158dad150bf02879668f72ce306445250838201"      # edk2-stable202408
EG91_ROM="$HERE/roms/EG/M4000-EnableGop91-LVDS.rom"
SUMS="219b1472de240fbc0887006a93b16a6635a5af478f80db5dcd719e1b7c74fd5a  vBiosInsert.sh
d6f8c2c75ace7ece77321633651caea1f6f0aeae86cbe9ce899653d1c0c0ad6f  drivers/EnableGop.efi
ef69dd6eaa461d28ee0d44f98f0cf915bf40878029a0bfc7716b1ae62f71455c  drivers/EnableGopDirect.efi
0c36c4ebca3c1a7713c3f676aec5a82c3a429ed7898e7fcce9a04782fb8f0d61  drivers/EnableGop91.efi"

die() { echo "✗ $*" >&2; exit 1; }
for t in git gcc make; do command -v "$t" >/dev/null || die "missing tool: $t"; done
[ -f "$EG91_ROM" ] || die "missing $EG91_ROM — run tools/fetch-roms.sh first"
B="$(mktemp -d)"; trap 'rm -rf "$B"' EXIT

get() { # repo commit dir paths…  — only the folders needed, at exactly that commit
  local repo="$1" commit="$2" dir="$B/$3"; shift 3
  git init -q "$dir"
  git -C "$dir" remote add origin "$repo"
  git -C "$dir" sparse-checkout set "$@"
  git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$commit"
  git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
}
echo "» fetching vBiosInsert.sh + EnableGop drivers (OpenCorePkg) …"
get "$OC_REPO" "$OC_COMMIT" oc Staging/EnableGop
echo "» fetching EDK2 BaseTools …"
get "$EDK2_REPO" "$EDK2_COMMIT" edk2 BaseTools/Source/C MdePkg/Include

echo "» compiling EfiRom + UEFIRomExtract …"
C="$B/edk2/BaseTools/Source/C"
{ make -C "$C/Common" HOST_ARCH=X64 -j"$(nproc)" && mkdir -p "$C/bin" && make -C "$C/EfiRom" HOST_ARCH=X64 EXTRA_LDFLAGS=-static; } \
  >"$B/build.log" 2>&1 || { tail -30 "$B/build.log" >&2; die "EfiRom build failed"; }
gcc -O2 -Wall -static -fshort-wchar -I"$C/Common" -I"$C/Include" -I"$C/Include/Common" \
  -I"$B/edk2/MdePkg/Include" -I"$B/edk2/MdePkg/Include/X64" \
  -o "$B/UEFIRomExtract" "$SRC/UEFIRomExtract.c" -L"$C/libs" -lCommon

rm -rf "$OUT"; mkdir -p "$OUT/bin" "$OUT/drivers"
S="$B/oc/Staging/EnableGop"
cp "$S/vBiosInsert.sh" "$OUT/"
cp "$S/Release/EnableGop_1.4.efi" "$OUT/drivers/EnableGop.efi"
cp "$S/Release/EnableGopDirect_1.4.efi" "$OUT/drivers/EnableGopDirect.efi"
cp "$C/bin/EfiRom" "$B/UEFIRomExtract" "$OUT/bin/"
strip "$OUT/bin/EfiRom" "$OUT/bin/UEFIRomExtract"
cat > "$OUT/bin/stat" <<'SH'
#!/bin/sh
# vBiosInsert.sh uses macOS's `stat -f%z FILE`; everything else goes to the real stat.
[ "$1" = "-f%z" ] && { shift; exec /usr/bin/stat -c %s "$@"; }
exec /usr/bin/stat "$@"
SH
chmod +x "$OUT"/bin/*

# The iMac9,1 needs Ausdauersportler's modified driver, published only inside his ROMs:
# it is the first EFI image, right after the legacy one.
legacy=$(( $(od -An -tu1 -j2 -N1 "$EG91_ROM") * 512 ))
tail -c +$((legacy + 1)) "$EG91_ROM" >"$B/eg91.rom"
"$OUT/bin/UEFIRomExtract" "$B/eg91.rom" "$OUT/drivers/EnableGop91.efi" || die "couldn't take EnableGop91 out of $(basename "$EG91_ROM")"

(cd "$OUT" && printf '%s\n' "$SUMS" | sha256sum -c --quiet -) || die "a file isn't the expected version"
cp "$B/oc/LICENSE.txt" "$OUT/LICENSE-OpenCorePkg.txt"
cp "$B/edk2/License.txt" "$OUT/LICENSE-edk2.txt"
cp "$HERE/roms/UPSTREAM-LICENSE" "$OUT/LICENSE-EnableGop91.txt"
cat > "$OUT/BUILDINFO" <<TXT
vBiosInsert.sh, EnableGop.efi, EnableGopDirect.efi (1.4): OpenCorePkg $OC_COMMIT, unmodified, BSD-3-Clause
EfiRom, and the decompressor in UEFIRomExtract: EDK2 $EDK2_COMMIT, BSD-2-Clause-Patent
UEFIRomExtract.c, stat: GopForge-Live tools/vbiosinsert-linux, MIT
EnableGop91.efi: from roms/EG/$(basename "$EG91_ROM"), IMAC-EFI-BOOT-SCREEN (GPL-3.0)
TXT
echo "✓ vendor/vbiosinsert ready"
