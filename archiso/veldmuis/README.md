# Veldmuis Archiso Profile

This directory contains the `archiso` profile used to build the Veldmuis
live/install ISO.

## Scope

- UEFI-only ISO boot.
- `systemd-boot` loader entries, with a normal and a safe-graphics entry.
- A live session that carries the same desktop the image installs
  (`veldmuis-desktop`), so the desktop, the browser and the file manager can be
  used before anything is written to disk.
- The smaller optional applications are installed too, so they can be tried
  before being selected in the installer: muis, the dotfiles helper and the two
  wallpaper plugins. Discord, qBittorrent, opencode and Codex CLI are
  install-time only; Syncthing stays out because it opened outbound connections
  during installation. Steam and Lutris are not offered.
- Calamares exposed as the graphical installer, with desktop actions for
  resetting installer state and collecting logs.
- Every package the installer can request, embedded under
  `/opt/veldmuis/repo`: the Veldmuis repositories plus a signed repository of
  official Arch packages. `/etc/veldmuis/offline-install` marks the image as
  complete, and the installer refuses to run without it.

## Design Notes

- The live session uses a passwordless `live` user for installer convenience.
  This is live-media-only behavior.
- `cow_spacesize=4G` raises the writable overlay from archiso's 256 MiB default,
  which a full Plasma session fills and then stalls on the USB stick.
- `zram-generator` provides compressed swap in RAM, so memory pressure does not
  become extra writes to the USB stick.
- The live session disables Baloo indexing and device auto-mounting through
  `/etc/xdg`. A mounted partition is what makes Calamares hide the "Erase disk"
  choice, and indexing adds writes for no benefit on an installer session.
- `veldmuis-installer-reset` clears leftover mounts, swap and volume groups and
  then starts the installer. The installer launcher runs its pre-flight before
  every start.
- `veldmuis-collect-logs` writes the installer logs and machine state to a USB
  stick, because `/tmp` is tmpfs and nothing survives a reboot.
- Debug builds set `VELDMUIS_DEBUG_SSH_PUBKEY` to a public key. The image then
  installs it for the live user, enables `sshd`, and is named with `-debug`.
  Release builds set `VELDMUIS_RELEASE_BUILD=1`, which refuses that combination.
- Broader project architecture and support boundaries are documented in
  `../../docs/architecture.md` and `../../SUPPORT.md`.
