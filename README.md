# GopForge-Live

**An all-in-one, bootable USB that gives upgraded Mac Pros and iMacs a native boot screen.**

Built for two kinds of Mac, and nothing else:

- **Mac Pro 4,1 / 5,1** (2009–2012): adds EnableGop to the Boot ROM so a modern
  graphics card shows the boot picker and Apple logo, and can crossflash a 4,1 to 5,1
  firmware.
- **iMac 2009–2011** (iMac9,1 – iMac12,2) **with an upgraded MXM graphics card**:
  flashes the card with Mac-compatible firmware so the internal screen shows the boot
  picker and macOS works with it.

![GopForge Live — Overview on a Mac Pro 5,1](docs/screenshots/overview-macpro.png)

> 🖥️ **iMac with a card you just swapped in? You still get a picture.** A new MXM card
> runs PC firmware and shows nothing on the iMac's screen at power-on. Boot the USB
> anyway: once Linux loads the card's driver, the internal display comes on and the app
> appears, so you can flash the card with the screen working. See
> [Swapped the GPU in an iMac?](#swapped-the-gpu-in-an-imac-flash-it-here-first)

> **Status: `0.6.0`** ([what's new](CHANGELOG.md))**.**
>
> - **iMac graphics firmware: out of beta.** A user has successfully updated an RX 480
>   in an iMac11,1 with it. Other cards use the same steps but
>   haven't all been tried, so keep your backup and read [docs/RECOVERY.md](docs/RECOVERY.md).
> - **Mac Pro Boot ROM (Add GOP cMP) and 4,1→5,1 Crossflash: still experimental.** The
>   EnableGop injector's output matches dosdude1's DXEInject byte for byte, and the
>   rebuild reproduces a real 5,1's Boot ROM (apart from the emptied NVRAM and the
>   template's stores and checksums), but no Boot ROM flash has been confirmed on real
>   hardware yet. Follow [docs/TESTING.md](docs/TESTING.md) and don't flash a Mac you
>   can't recover.
> - **Firmware you build on the Advanced page: untested on real cards.** Flashing it needs
>   Expert Mode.
> - **DVD:** boots and saves to USB in a virtual machine; not yet tried in a real Mac's drive.

GopForge-Live is a guided app (with a text-mode fallback) that runs inside the
[GRML-FLASH](https://github.com/Ausdauersportler/GRML-FLASH) live environment and
automates the whole path to a native pre-boot picker on an old Mac with a modern
GPU:

1. **Detect** the Mac model (`dmidecode`) and installed GPU(s) (`lspci`).
2. **Recommend** a known-good, GOP-enabled vBIOS from a curated catalog.
3. **Back up and flash** the GPU vBIOS (`amdvbflash` / `nvflash`).
4. **Update a Mac Pro's firmware** to 144.0.0.0.0, including a **4,1 → 5,1 crossflash** (experimental, see below).
5. **Dump → patch → flash** the Mac BootROM: `flashrom` reads it,
   [GopForge](https://github.com/KurdtNervanna/GopForge) injects EnableGop, and
   `flashrom` writes it back — all on Linux. GopForge's injector (dosdude1's
   DXEInject) is macOS-only, so the USB carries a Linux build of the same engine:
   [tools/dxeinject-linux](tools/dxeinject-linux/README.md) (validated against
   Apple's MP51.fd 144.0.0.0.0).

## Quick start

1. Download from [**Releases**](https://github.com/KurdtNervanna/GopForgeLive/releases):
   - **USB stick (recommended):** `gopforge-live-<version>.img.xz`. Write it to a stick of
     2 GB or more with [balenaEtcher](https://etcher.balena.io/), which reads the `.xz`
     directly. This erases the stick, so if you're updating, copy the `gopforge-live`
     folder with your backups off it first.
   - **DVD:** `gopforge-live-<version>.iso` to burn from Windows or Linux, or
     `gopforge-live-<version>.dmg` to burn on a Mac. It's about 1 GB, so use a DVD±R (a
     700 MB CD is too small).
2. Plug in a **wired USB keyboard**, and a wired mouse if you have one. Bluetooth isn't
   supported, so a Magic Mouse won't work, but
   [the keyboard alone is enough](docs/INSTALL.md#before-you-start-keyboard-and-mouse).
3. Boot the Mac holding **⌥ Option** and pick **EFI Boot**. The app starts by itself.
4. Follow [docs/TESTING.md](docs/TESTING.md). It walks you through backing up before
   anything is flashed.

**Booting from a DVD?** A disc can't be written to, so backups and the log stay in memory
until you choose **Save to USB…** at the bottom of the sidebar and pick a FAT32 or exFAT
USB drive. Nothing is flashed until they're saved. See
[docs/INSTALL.md](docs/INSTALL.md#b-dvd).

## Swapped the GPU in an iMac? Flash it here first

An iMac with a newly installed MXM card that hasn't been flashed yet shows **nothing on
its screen** at power-on: no chime picture, no boot picker, no Apple logo. The card is
working, but its firmware doesn't support the Mac's pre-boot display. macOS often won't
drive the internal panel with it either. You don't need another computer or an external
monitor to fix that. GopForge-Live brings the screen up itself:

1. Plug in the GopForge-Live USB and a wired USB keyboard (no Bluetooth), and disconnect any other external drives.
2. Power on holding **⌥ Option**. The Startup Manager is running even though the screen
   is dark. After about 10 seconds press **→** then **Return** to pick the USB (it
   normally sits to the right of the internal disk).
3. Wait a minute or so. When Linux loads the card's driver, **the internal display
   lights up and the app opens**.
4. In **Graphics Card**, back up the card's original firmware, then flash the firmware
   the app recommends for your iMac and card.
5. Restart. You should now see the boot picker and Apple logo, with macOS using the
   card.
6. **Please share the backup from step 4.** See
   [Share your firmware](#share-your-firmware).

If the screen stays dark: try step 2 again, since it's easy to miss blind. On the
iMac9,1 and 21.5" iMac10,1 (LVDS panels), Polaris and Navi cards have no LVDS output at
all, so they can't light the internal screen. You'll need a card from the
[compatibility table](#imac-20092011--graphics-firmware-mxm-upgrades) that supports
LVDS. 27" iMacs with Saturn, Tonga, Pitcairn or RX 5500 XT cards can also stay dark
before macOS loads until the
[backlight add-on](https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN/wiki/Add-on-PCB)
is fitted. As a last resort, GRML-FLASH accepts SSH over Ethernet (see its
[README](https://github.com/Ausdauersportler/GRML-FLASH)).

## The app

The USB boots straight into a full-screen, macOS-style app (Firefox kiosk + a local
Python backend over the same engine as the text wizard): a device overview, guided
**Add GOP cMP**, **4,1→5,1 Crossflash** and **Graphics Card** flows with live progress,
backups, the ROM library, an activity log, and an **Advanced** page for firmware builders. It falls back to the text wizard automatically if graphics can't
start. See [docs/GUI.md](docs/GUI.md) — including `dev/run-gui-dev.sh`, which runs the
app against simulated hardware on any Linux/WSL box.

Also on the stick:

- **Full Hardware Report** (Overview): processors, every memory module, PCI and USB
  devices, Wi-Fi, Bluetooth, disks with SMART health, sensors and EFI boot entries, saved
  to `gopforge-live/reports/` on the USB.
- **Graphics-card firmware backups on a Mac Pro**, too (flashing a card stays iMac-only).
- **Advanced** *(only for people who build firmware)*: strip the legacy code from older AMD
  firmware with Ausdauersportler's `vbios-strip` and add EnableGop with OpenCore's
  `vBiosInsert.sh`. The result is untested, so flashing it needs Expert Mode. See
  [docs/GUI.md](docs/GUI.md#advanced-build-graphics-firmware).
- **Back Up for Submission**: an iMac card the library doesn't cover gets its firmware
  and a README with its IDs saved to `gopforge-live/submissions/`, and **Post on
  MacRumors…** opens the iMac graphics-upgrade thread so you can attach it (Ethernet needed).
  After flashing a supported card, the app offers the same for its original firmware. See
  [Share your firmware](#share-your-firmware).

### Screenshots

| Mac Pro 4,1 / 5,1 — Add GOP cMP | |
|---|---|
| ![Boot ROM: backup inspected, choose the EnableGop variant](docs/screenshots/bootrom-patch.png) | ![Boot ROM: patched image validated, ready to flash](docs/screenshots/bootrom-flash.png) |
| **Patch** — the backup is inspected, then you pick Standard or Direct EnableGop. | **Flash** — every check is shown before anything is written. |
| ![Typed confirmation before flashing](docs/screenshots/bootrom-confirm.png) | ![Backups with in-app Restore](docs/screenshots/backups.png) |
| **Confirm** — type `FLASH BOOTROM`; the button only arms after three seconds. | **Backups** — every firmware image is kept on the USB and can be restored. |

| iMac 2009–2011 — graphics firmware | |
|---|---|
| ![iMac12,2 overview in light mode](docs/screenshots/overview-imac-light.png) | ![Firmware ranked for the iMac's display and card](docs/screenshots/gpu-firmware.png) |
| **Overview** (light mode) — the model, display type and card are detected. | **Firmware** — ranked for this exact iMac and card (EnableGop first); anything that can't work is locked. |

| Advanced — for people who build firmware | |
|---|---|
| ![The Advanced page, locked behind a warning](docs/screenshots/advanced-locked.png) | ![EnableGop added to a library file](docs/screenshots/advanced-build.png) |
| **Locked by default** — it points everyone else to Graphics Card. | **Build** — strips if needed, adds EnableGop and checks the new file. |

<sub>Screenshots are of the real app running on its built-in simulated hardware
(`dev/run-gui-dev.sh`), captured with `py dev/screenshots.py`.</sub>

## Compatible hardware

### Mac Pro 4,1 / 5,1 — Boot ROM (EnableGop)

EnableGop goes into the Mac Pro's Boot ROM and makes the firmware use the graphics card's
own **UEFI GOP**, so it works with any card whose firmware has GOP: for example Radeon
RX 400/500, Vega and RX 5000/6000 cards, and NVIDIA cards with UEFI firmware. Cards
without GOP in their firmware (e.g. Fury/Fiji and many older or ex-mining AMD cards)
also need a GOP vBIOS on the card itself. A Mac Pro 4,1 flashed to 5,1 firmware is
supported. Mac Pro 3,1 and earlier are not.

### Mac Pro 4,1 / 5,1 — firmware update and 4,1 → 5,1 crossflash (experimental)

**4,1→5,1 Crossflash** rebuilds the Boot ROM on a clean **144.0.0.0.0** template. It follows
[Borowski's template guide](https://forums.macrumors.com/threads/guide-how-to-rebuild-update-mac-pro-4-1-5-1-bootrom-with-template-files.2437082/)
and does each step in code:

1. Your serial number and other Fsys entries, your Gaid entries, and the MAC address /
   LBSN block are moved from your backup into the template.
2. Every checksum is recomputed.
3. The result is re-read and checked against your backup before anything is written.

Because NVRAM starts empty, this also clears a firmware password and the stale NVRAM that
older crossflashes leave behind. You can add EnableGop in the same step.

- **You supply the template.** It contains Apple firmware, so it isn't included: copy
  `templates.zip` from the guide into `gopforge-live/templates/` on the USB. The app only
  accepts the known file (checked by SHA-256).
- **It writes the whole chip, boot block included.** It needs flash mode (hold the power
  button until the beep) and a CH341A programmer on hand.
- **4,1 → 5,1 isn't verified yet.** It's tested against synthetic data and real 5,1 images
  but hasn't been run on a real 4,1, so writing a 4,1 requires Expert Mode.

### iMac 2009–2011 — graphics firmware (MXM upgrades)

The app picks firmware for your exact iMac and card from the
[IMAC-EFI-BOOT-SCREEN](https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN) library
by Ausdauersportler. His files are included exactly as he published them: every build
compares them byte for byte, and a daily check opens an issue here when he changes them, so
the next release can pick them up.

- **EG** is GOP firmware with the EnableGop driver built in. It's the only kind that shows
  the Mac boot picker by itself, so the app recommends it first. eDP and LVDS versions
  aren't interchangeable.
- **EG91** is the EnableGop variant the iMac9,1 needs.
- **GOP** has AMD's UEFI driver only. There's no boot picker unless you use OpenCore or
  add EnableGop to the iMac's own firmware.
- **EG2** uses Apple's own EG2 driver. Most of these need Apple's CoreEG2 driver in the iMac's
  firmware or in OpenCore as well.
- **UGA** is the legacy boot screen, on HDMI only.

"LVDS iMacs" are the iMac9,1 and the 21.5" iMac10,1 (A1311). Polaris and Navi cards have
no LVDS output, so on those iMacs they can't show the internal boot screen.

**Backlight add-on (27-inch iMacs only):** cards with Saturn, Tonga or Pitcairn chips, and
the RX 5500 XT, can't switch the backlight on before macOS loads, so the screen stays dark at
boot. A small [add-on PCB](https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN/wiki/Add-on-PCB)
on the backlight cable fixes it. 21.5-inch iMacs don't need it. The app warns you when your
iMac and card need one.

<!-- compat:start -->
| Card | Chip | PCI ID | Firmware types | LVDS iMacs | 27″ backlight add-on | Notes |
|---|---|---|---|---|---|---|
| AMD FirePro M4000 | GCN1 | `1002:682d` | GOP, EG2, EG, EG91, UGA | ✓ | — | Good low-power card, works down to iMac9,1. |
| AMD FirePro M5100 | GCN1 | `1002:6821` | GOP, EG2, EG, EG91, UGA | ✓ | — | Match the memory vendor (Elpida/Samsung vs Hynix AFR/BFR/AFS) to your card. A wrong memory ROM can corrupt VRAM training. |
| AMD FirePro M6000 | GCN1 | `1002:6825` | GOP, EG2, EG, EG91, UGA | ✓ | — |  |
| AMD FirePro M6100 | GCN2 | `1002:6640` | EG, EG91 | ✓ | **Needed** | Runs hot — overheats the iMac9,1 under load. Match the memory vendor. Only EnableGop (EG) ROMs are published for this card. |
| AMD FirePro W5170M | GCN1 | `1002:6820` | GOP, EG2, EG, EG91, UGA | ✓ | — |  |
| AMD FirePro W6150M | GCN2 | `1002:6646` | GOP, EG | — | **Needed** | Runs hot — overheats the iMac9,1 under load. |
| AMD FirePro W6170M | GCN2 | `1002:6646` | GOP, EG2, EG, EG91 | — | **Needed** | Runs hot — overheats the iMac9,1 under load. |
| AMD FirePro W7170M | GCN3 | `1002:6921` | EG2, EG | — | **Needed** |  |
| AMD FirePro S7100X | GCN3 | `1002:6930`, `1002:6939` | GOP, EG2, EG | — | **Needed** |  |
| AMD Radeon Pro WX3200 | GCN4-Polaris | `1002:6981` | GOP, EG | ✗ (eDP only) | — | Polaris/GCN4: no LVDS. Internal boot screen only on eDP iMacs (11,x/12,x). |
| AMD Radeon Pro WX4130 | GCN4-Polaris | `1002:67e8` | GOP, EG2, EG | ✗ (eDP only) | — | Polaris/GCN4: no LVDS (eDP iMacs only). If your VRAM differs, try the ALT_VRAM variant. |
| AMD Radeon Pro WX4150 | GCN4-Polaris | `1002:67e8` | GOP, EG2, EG | ✗ (eDP only) | — | Polaris/GCN4: no LVDS (eDP iMacs only). Match VRAM (std vs ALT_VRAM) and memory (HynixAJR variant) to your board. |
| AMD Radeon Pro WX4170 | GCN4-Polaris | `1002:67e8` | GOP, EG2, EG | ✗ (eDP only) | — | Polaris/GCN4: no LVDS (eDP iMacs only). |
| AMD Radeon Pro WX7100 | GCN4-Polaris | `1002:67c0` | GOP, EG2, EG | ✗ (eDP only) | — | Polaris/GCN4: no LVDS (eDP iMacs only). |
| AMD Radeon Pro RX470 | GCN4-Polaris | `1002:67df` | GOP, EG2 | ✗ (eDP only) | — | Device 67df is shared with RX480/570/580/590 — confirm this is an RX470 mobile before flashing. Polaris: eDP iMacs only. |
| AMD Radeon Pro RX480 | GCN4-Polaris | `1002:67df` | GOP, EG2, EG | ✗ (eDP only) | — | Device 67df is shared with RX470/570/580/590 — confirm the exact board. Polaris: eDP iMacs only. |
| AMD Radeon Pro RX5500XT | RDNA1 | `1002:7340` | EG2, EG | ✗ (eDP only) | **Needed** | Navi. In macOS, brightness control needs the legacy-vBIOS SSDT/DeviceProperties mod (upstream README, note 4); on 27-inch iMacs the boot screen also… |
| AMD Radeon RX6600M | RDNA2 | `1002:73ff` | EG | ✗ (eDP only) | — | New upstream (Dec 2026). The internal screen can stay dark until the login screen: the firmware can't switch its backlight on. Not every board boots… |
| AMD Radeon Pro M370 | GCN1 | `1002:6820` | EG2 | — | — |  |
| AMD Cape Verde XTA generic | GCN1 | `1002:6821` | EG2 | — | — | Generic Venus/Cape Verde XTA (device 6821) fallback. |
| AMD Radeon HD 7950 Mac | GCN1 | `1002:679a` | UGA | — | — | Legacy UGA boot-screen ROM only. |
| AMD Radeon R9 M290X | GCN1 | `1002:6801` | UGA | — | **Needed** | Marked UNTESTED upstream. |

| iMac | Screen | Panel | Notes |
|---|---|---|---|
| iMac9,1 | 24″ | LVDS | A1225 24". Needs EnableGop91/LVDS ROMs. Best cards: M4000, M5100, W5170M, M6000. AVOID M6100/W6170M/W6150M (overheat under load). |
| iMac10,1-A1311 | 21.5″ | LVDS | 21.5" LVDS. Use LVDS ROMs. Polaris/GCN4 (WX/RX) have no LVDS: internal boot screen only via external DP + driver board. |
| iMac10,1-A1312 | 27″ | eDP | 27" eDP. EG2 shows a white screen here — use EG or GOP only. |
| iMac11,1 | 27″ | eDP | 27" eDP. |
| iMac11,2 | 21.5″ | eDP | 21.5" eDP. |
| iMac11,3 | 27″ | eDP | 27" eDP. |
| iMac12,1 | 21.5″ | eDP | 21.5" eDP. |
| iMac12,2 | 27″ | eDP | 27" eDP. Only card enabling BOTH external connectors + boot screen where noted. |
<!-- compat:end -->

<sub>Generated from [`catalog/imac-boot-screen-matrix.json`](catalog/imac-boot-screen-matrix.json)
(the same rules the app enforces) with `py dev/compat-table.py --write`. Firmware the app knows won't
work on your model (e.g. EG2 on the 27" iMac10,1) is blocked.</sub>

## Share your firmware

Every ROM in the library was built from a card's **original firmware** that someone
shared. The library can only grow, and keep up with new cards, if people keep posting
theirs. GopForge-Live always saves the original before it writes anything, so you
already have a copy. Please share it whenever you can, especially if:

- your card **isn't in the library** yet (the app offers **Back Up for Submission**),
- it's a **newly released card**, or a new board or memory vendor (Hynix, Samsung,
  Elpida…) of a known one,
- its firmware **version or part number** (`113-…`) differs from what's already posted,
- it's a **Mac Pro** card: graphics backups work there too.

**How:** after a backup or a flash, choose **Prepare for Submission**. The app puts the
`.rom` and a `README.txt` (Mac model, PCI and subsystem IDs, part number, no serial
numbers) in `gopforge-live/submissions/` on the USB. Then:

- **iMac cards:** post both files in the MacRumors
  [2011 iMac Graphics Card Upgrade](https://forums.macrumors.com/threads/2011-imac-graphics-card-upgrade.1596614/)
  thread, where new iMac firmware gets built. **Post on MacRumors…** opens it from inside
  the app (Ethernet needed), or copy the folder to another computer.
- **Any card:** submit it to the [TechPowerUp VGA BIOS Collection](https://www.techpowerup.com/vgabios/)
  with GPU-Z on Windows (TechPowerUp only accepts uploads through GPU-Z).

GopForge-Live never uploads anything by itself. You choose what to post and where.

## Why it exists

GRML-FLASH gives you the tools but makes you drive them by hand. GopForge injects
EnableGop but relies on macOS-only Rom Dump to dump/flash the BootROM. GopForge-Live
stitches them together: `flashrom` *is* the dump/flash step GopForge leaves out, so
one USB does both the **GPU vBIOS** side and the **BootROM** side, with detection,
recommendation, mandatory backups, and confirmations wrapped around them.

## Layout

```
bin/gopwizard.sh        # text wizard (whiptail; falls back to plain prompts)
bin/gfl-api             # JSON API over the engine (used by the GUI)
gui/                    # graphical app: server.py, session.sh, static/ SPA, firefox/ prefs
dev/                    # run-gui-dev.sh + mock hardware for developing off-Mac
bin/lib/                # ui, detect, library, vbios (+ vbios_check.py), bootrom, safety
catalog/                # imac-boot-screen-matrix.json + SCHEMA.md (model/panel/memory rules)
docs/                   # INSTALL / TESTING / WORKFLOW / RECOVERY / GUI / REMASTER
tools/                  # fetch-*, dxeinject-linux, vbiosinsert-linux, remaster-image, make-iso, build-release,
                        #   release-check, check-roms (library = upstream's?), rom-updates (daily check)
.github/workflows/      # release.yml (builds the images), rom-updates.yml (daily check for new ROMs)
CHANGELOG.md            # what's new; the release notes are taken from it
flash-usb/              # Windows/macOS/Linux USB writers + base-image fetcher
vendor/gopforge/        # populated by tools/fetch-vendor.sh (not committed)
vendor/vbios-strip/     # Ausdauersportler's stripper (GPL-3.0, populated by tools/fetch-roms.sh, not committed)
vendor/vbiosinsert/     # OpenCore's vBiosInsert.sh + Linux tools (tools/vbiosinsert-linux/build.sh, not committed)
roms/                   # full IMAC-EFI-BOOT-SCREEN vBIOS library (GPL-3.0, fetched, not committed)
```

## Make the bootable USB (Windows / macOS / Linux)

Releases are built by GitHub Actions ([`.github/workflows/release.yml`](.github/workflows/release.yml))
with one script, which you can also run yourself on Linux or WSL:

```bash
sudo tools/build-release.sh --install-deps   # → dist/: USB .img.xz, DVD .iso + .dmg, SHA256SUMS.txt
```

It pins the GRML-FLASH base image, audits every image with `tools/release-check.sh`, and
is described step by step in [docs/INSTALL.md](docs/INSTALL.md#build-the-images-yourself-linux-or-wsl-as-root).
The manual steps it automates:

```bash
./tools/fetch-vendor.sh                 # GopForge + EnableGop tooling
./tools/fetch-roms.sh                   # the whole IMAC-EFI-BOOT-SCREEN vBIOS library
./tools/vbiosinsert-linux/build.sh      # vBiosInsert.sh + its Linux tools (Advanced page)
sudo ./tools/dxeinject-linux/build.sh   # Linux DXEInject (Boot ROM patching on the USB)
./flash-usb/get-base-image.sh           # download the GRML-FLASH base image
sudo ./flash-usb/write-image-linux.sh <image.img> /dev/sdX      # Linux
sudo ./flash-usb/write-image-macos.sh <image.img> /dev/diskN    # macOS
#   Windows (elevated PowerShell):
#   .\flash-usb\write-image-windows.ps1 -Image C:\path\grml-flash.img
```

Each writer erases the stick, writes the bootable image, and copies the wizard +
ROM library onto its FAT partition. See [flash-usb/README.md](flash-usb/README.md).
(Already have a GRML-FLASH USB? Skip the writers and use
`./tools/install-to-usb.sh /mnt/usb`.)

**All-in-one auto-launch image (Linux):** `tools/remaster-image.sh` bakes the wizard +
ROM library into a single bootable file that launches on boot (via an additive
live-boot squashfs module — the base image's Mac/PC boot is left untouched):
```bash
sudo ./tools/remaster-image.sh --img grml-flash.img --out gopforge-live.img
sudo ./flash-usb/write-image-linux.sh gopforge-live.img /dev/sdX --no-install
```
See [docs/REMASTER.md](docs/REMASTER.md). This is the recommended path: its auto-launch
is verified in QEMU (UEFI) and on a real Mac Pro. (`tools/build-image.sh`, which wires
autostart onto the data partition without remastering, is older and untested.)

## Boot the target machine

Power on the Mac holding **⌥ Option** and pick the USB or DVD (**EFI Boot**). Both
open the app automatically (text wizard as fallback); on a plain GRML-FLASH USB
run `sudo bash bin/gopwizard.sh`. It **detects the machine and offers only what applies**:

| Machine | Offered |
|---------|---------|
| Mac Pro 5,1 / 4,1 | BootROM EnableGop (dump → GopForge → flash). GPU flash off. |
| Supported iMac (2009–2011) | Guided GPU vBIOS flashing. BootROM path off. |
| Mac Pro 3,1 & earlier / other / non-Apple | Nothing (Expert override available). |

See [docs/INSTALL.md](docs/INSTALL.md) and [docs/WORKFLOW.md](docs/WORKFLOW.md).

## Safety model

- The wizard is **machine-gated**: it will not offer a path that doesn't apply to
  the detected machine (an unsupported machine gets nothing unless you knowingly
  enable the Expert override).
- Every hardware write is preceded by a **verified backup** (size + sha256), and
  **Backups › Restore** puts any of them back from inside the app. When the session
  started from a DVD, nothing is written until those backups are saved to a USB drive
  (**Save to USB…**), so they survive the restart if a flash goes wrong.
- GPU ROMs are recommended from the **iMac boot-screen matrix**, which detects your
  iMac model + GPU and marks each candidate **✓ suitable / ⚠ caution / ✗ won't work**
  (Polaris has no LVDS; iMac9,1 needs EnableGop91; memory-vendor ROMs must match your
  VRAM). A ✗ from a method the model *forbids* (e.g. **EG2 white-screens on iMac10,1
  A1312**) is **hard-blocked**. Where `dmidecode` is ambiguous (iMac10,1 A1311 vs
  A1312) the wizard asks which model you have first.
- Firmware built on the **Advanced** page is untested, so it's stricter: it can be flashed
  only in Expert Mode, onto a card with the same PCI ID, with that card's backup already on
  a USB drive. A file that was only stripped can't be flashed at all.
- BootROM writes require a **double confirmation**; GopForge itself refuses to
  patch anything that isn't a MacPro4,1/5,1 image. A patched BootROM may differ from
  the backup **only inside the DXE volume** — NVRAM, serial/board data, microcode and
  the boot block must be byte-identical, or it is discarded / refused for writing.
  The chip is re-read right before the write and must still equal that backup.
- Read [docs/RECOVERY.md](docs/RECOVERY.md) and keep a CH341A handy for the
  BootROM path.

## Credits

Builds on [Ausdauersportler/GRML-FLASH](https://github.com/Ausdauersportler/GRML-FLASH),
Ausdauersportler's [IMAC-EFI-BOOT-SCREEN](https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN)
library and `vbios-strip`,
[KurdtNervanna/GopForge](https://github.com/KurdtNervanna/GopForge),
EnableGop and `vBiosInsert.sh` by Mike Beaton from acidanthera's OpenCore, dosdude1's DXEInject, and
[LongSoft/UEFITool](https://github.com/LongSoft/UEFITool) (the engine behind the Linux
injector, BSD-2-Clause). Not affiliated with Apple. Bundled third-party components and
their licenses: [THIRD-PARTY.md](THIRD-PARTY.md).

## License

MIT — see [LICENSE](LICENSE).
