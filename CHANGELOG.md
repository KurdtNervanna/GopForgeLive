# Changelog

Newest first. Downloads are on the
[Releases](https://github.com/KurdtNervanna/GopForgeLive/releases) page, and each release's
notes start with its section from this file.

## 0.6.0 (2026-12-31)

**iMac graphics firmware leaves beta.** A MacRumors user updated an RX 480 in an iMac11,1 with
GopForge Live. Mac Pro Boot ROM flashing and the 4,1→5,1 Crossflash are still experimental.

### New
- **More firmware in the library:** the RX 6600M, the M4000 for the iMac9,1, and three M5100
  versions with EnableGop. Three M5100 GOP files were corrected by their author.
- **EnableGop firmware is now recommended first,** because it's the only kind that shows the
  Mac boot picker by itself. The app also warns about eDP firmware on LVDS iMacs, and about
  firmware made for a different PCI ID.
- **Advanced page, for people who build firmware.** It strips the legacy code from AMD
  firmware with Ausdauersportler's `vbios-strip` and adds EnableGop with OpenCore's
  `vBiosInsert.sh`. You don't need it to get a boot picker. Nothing built with it has been
  tried on a real card, so flashing the result needs Expert Mode and a saved backup.
  [How it works](https://github.com/KurdtNervanna/GopForgeLive/blob/main/docs/GUI.md#advanced-build-graphics-firmware)

### Fixed
- **Shut Down no longer drops you into Firefox.** Without a mouse, Tab could move into the
  browser's hidden toolbar. The toolbar is gone, and every screen works from the keyboard.
- An RX 470 and an RX 480 are no longer guessed from a name that lists both.

### Good to know
- **Bluetooth isn't supported,** so a Magic Mouse or wireless Apple keyboard won't work. Use a
  wired USB keyboard; a mouse is optional.
  [Keyboard keys](https://github.com/KurdtNervanna/GopForgeLive/blob/main/docs/INSTALL.md#before-you-start-keyboard-and-mouse)
- **Ausdauersportler's BIOS files are included unmodified.** Every build now checks them byte
  for byte against his library, and a daily check reports when he changes them.
- To update, write the new image to your USB stick. That erases it, so copy your
  `gopforge-live` folder with the backups somewhere safe first.

## 0.5.0-beta (2026-10-20)

- DVD images (`.iso` and `.dmg`) alongside the USB image.
- **Save to USB:** a session started from a DVD can move its backups and log to a USB drive,
  and nothing is flashed before that.
- Release files are built and checked by GitHub Actions.

## 0.4.0-beta (2026-10-05)

- 4,1→5,1 Crossflash (experimental).
- Full Hardware Report, graphics firmware backups on a Mac Pro, and Back Up for Submission.

Older versions: see [Releases](https://github.com/KurdtNervanna/GopForgeLive/releases).
