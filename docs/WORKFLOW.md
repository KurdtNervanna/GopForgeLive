# GopForge-Live workflow

The goal is a **native pre-boot GOP screen** on an EFI-era Mac with a modern GPU.
There are **two** independent targets. The wizard detects the machine first and
only offers the one that applies: **Mac Pro 4,1/5,1 → BootROM branch**,
**supported iMac 2009–2011 → GPU vBIOS branch**, everything else → nothing (an
Expert override can unlock both, at your own risk).

```
                 ┌─────────────────────────────────────────┐
                 │  Detect: dmidecode (model) + lspci (GPU) │
                 └───────────────┬─────────────────────────┘
                                 │
        ┌────────────────────────┴───────────────────────────┐
        │                                                     │
  ┌─────▼──────────────┐                        ┌─────────────▼─────────────┐
  │ GPU vBIOS branch   │                        │ Mac BootROM branch        │
  │ (amdvbflash/nvflash)│                       │ (flashrom + GopForge)     │
  │                    │                        │                           │
  │ detect card+model  │                        │ dump ROM (flashrom -r)    │
  │ → matrix match     │                        │ → GopForge --check (ID)   │
  │   (✓/⚠/✗ per model)│                        │ → GopForge --inject       │
  │ → backup vBIOS     │                        │   (Linux DXEInject)       │
  │ → flash GOP vBIOS  │                        │ → changes-confined check  │
  │                    │                        │ → re-read chip = backup?  │
  │                    │                        │ → flashrom -w (write back)│
  └────────────────────┘                        └───────────────────────────┘
```

## Which branch do I need?

It depends on where GOP is missing:

| Situation | Fix |
|-----------|-----|
| GPU vBIOS already has GOP (e.g. Vega 64, many Mac-EFI cards) | **BootROM branch only** — inject EnableGop so the Mac's firmware exposes the picker. |
| GPU vBIOS has **no** GOP (Fury/Fiji, many ex-mining/older AMD) | **Both** — burn GOP into the GPU vBIOS *and* inject EnableGop into the BootROM. |
| You only want the GPU flashed (e.g. MXM iMac upgrade) | **GPU vBIOS branch only.** Pick EnableGop (EG) firmware, which shows the picker by itself. |
| You build firmware yourself | The app's **Advanced** page: strip the legacy code, add EnableGop. See [GUI.md](GUI.md#advanced-build-graphics-firmware). |

## Decisive test (from GopForge's own findings)

After a BootROM EnableGop flash, run OpenCore's `BootKicker.efi`:
- Apple picker appears → GOP plumbing works. If the screen was black before the
  picker, try the **EnableGopDirect** variant.
- Nothing appears at all → the **GPU** has no usable GOP; do the GPU vBIOS branch.

On a non-native GPU a silent boot won't draw the grey Apple logo — **hold ⌥
(Option) at power-on** to get the native picker pre-OpenCore. A monitor that
gets signal at the chime but stays black until the picker is often success, not
failure.

## Safety rules the wizard enforces

- **Machine-gated**: only the branch that applies to the detected machine is offered
  (Mac Pro 4,1/5,1 → BootROM; supported iMac → GPU vBIOS; anything else → nothing,
  unless the Expert override is knowingly enabled).
- Every write is preceded by a **verified backup** (size + sha256).
- Each candidate ROM is marked **✓ / ⚠ / ✗** for the detected model. A ✗ caused by a
  method the model forbids (e.g. **EG2 on iMac10,1 A1312** = white screen) is
  **hard-blocked** — you can't select it unless Expert override is on.
- Firmware built on the **Advanced** page can be flashed only in Expert Mode, onto a card with
  the same PCI ID, and only with that card's backup saved to a USB drive.
- For models `dmidecode` can't tell apart (iMac10,1 A1311 vs A1312), the wizard
  **asks which one you have** before applying the rules.
- The BootROM write requires a **double confirmation**.
- GopForge refuses to inject into anything that isn't a MacPro4,1/5,1 image
  (size + insertion-point GUID), so a wrong dump can't be patched.
- A patched Boot ROM may differ from its backup **only inside the DXE volume** that
  holds the insertion point — NVRAM, serial/board data, microcode and the boot block
  must be byte-identical, or the image is discarded.
- Right before writing, the chip is **re-read and must still equal the backup** the
  patch was made from; otherwise nothing is written (a stale image would roll NVRAM back).
- **Restore** is built in (Backups › Restore) and gated the same way — see
  [RECOVERY.md](RECOVERY.md).
