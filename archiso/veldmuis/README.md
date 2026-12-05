# Veldmuis Archiso Profile

This directory contains the `archiso` profile used to build the Veldmuis
live/install ISO.

## Scope

- UEFI-only ISO boot.
- `systemd-boot` loader entries.
- A minimal live session: kernel, firmware, Plasma, Konsole and Calamares. The
  target desktop and its applications are not installed into the live image.
- Calamares exposed as the graphical installer in the live Plasma session.
- Normal and safe-graphics live boot entries.

## Design Notes

- The live session uses a passwordless `live` user for installer convenience.
  This is live-media-only behavior.
- The ISO does not embed a package repository. The installer resolves both
  Veldmuis and Arch packages from their signed network repositories, so the
  image is a network installer.
- Broader project architecture and support boundaries are documented in
  `../../docs/architecture.md` and `../../SUPPORT.md`.
