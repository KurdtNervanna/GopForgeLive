// UEFIRomExtract — Linux stand-in for the macOS tool vBiosInsert.sh calls.
//
//   UEFIRomExtract <rom> <out.efi>
//
// Writes the (decompressed) EFI program of the PCI option-ROM image at the start of <rom>.
// Decompression is EDK2's (BaseTools Common library). As vBiosInsert.sh expects, errors
// go to stdout and make the exit status non-zero.
//
// SPDX-License-Identifier: MIT
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <Common/UefiBaseTypes.h>
#include "Decompress.h"

static int die(const char *msg) { printf("UEFIRomExtract: %s\n", msg); return 1; }
static unsigned rd16(const unsigned char *p) { return p[0] | p[1] << 8; }

int main(int argc, char **argv) {
  if (argc != 3) return die("usage: UEFIRomExtract <rom> <out.efi>");
  FILE *f = fopen(argv[1], "rb");
  if (!f) return die("can't open the ROM");
  static unsigned char d[16 << 20];
  size_t n = fread(d, 1, sizeof d, f);
  fclose(f);

  if (n < 0x1A || rd16(d) != 0xAA55) return die("no PCI option ROM at the start of the file");
  size_t pcir = rd16(d + 0x18), size = (size_t)rd16(d + 2) * 512, off = rd16(d + 0x16);
  if (pcir + 0x16 > n || memcmp(d + pcir, "PCIR", 4)) return die("no PCIR structure");
  if (d[pcir + 0x14] != 3 || memcmp(d + 4, "\xF1\x0E\0\0", 4)) return die("not an EFI image");
  if (size > n || off + 8 > size) return die("image is truncated");

  unsigned char *src = d + off, *out = src;
  UINT32 len = (UINT32)(size - off), dst = len, scratch = 0;
  if (rd16(d + 0x0C) == 1) {
    if (EfiGetInfo(src, len, &dst, &scratch) != EFI_SUCCESS || dst == 0 || dst > (64u << 20)) return die("bad compressed data");
    void *tmp = malloc(scratch);
    out = malloc(dst);
    if (!out || !tmp) return die("out of memory");
    // EfiRom and AMD use the EFI 1.1 format; Tiano is the fallback, told apart by the MZ header.
    if ((EfiDecompress(src, len, out, dst, tmp, scratch) != EFI_SUCCESS || memcmp(out, "MZ", 2)) &&
        (TianoDecompress(src, len, out, dst, tmp, scratch) != EFI_SUCCESS || memcmp(out, "MZ", 2)))
      return die("decompression failed");
  } else if (rd16(d + 0x0C) != 0) return die("unknown compression type");

  f = fopen(argv[2], "wb");
  if (!f || fwrite(out, 1, dst, f) != dst || fclose(f)) return die("can't write the output");
  return 0;
}
