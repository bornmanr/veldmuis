# Troubleshooting

This guide covers the first checks for common Veldmuis install, boot, package,
and graphics problems.

## Verify The ISO First

Before debugging install behavior, authenticate the signed manifest and verify
the ISO checksum it records:

```sh
curl -fL -o veldmuis.gpg \
  https://raw.githubusercontent.com/bornmanr/veldmuis/main/packages/veldmuis-keyring/veldmuis.gpg
curl -fL -o network.manifest.txt https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt
curl -fL -o network.manifest.txt.sig https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt.sig
gpgv --keyring ./veldmuis.gpg network.manifest.txt.sig network.manifest.txt
release_path="$(awk -F= '$1 == "release_path" { print $2; exit }' network.manifest.txt)"
iso_name="$(awk -F= '$1 == "iso_name" { print $2; exit }' network.manifest.txt)"
expected_sha256="$(awk -F= '$1 == "sha256" { print $2; exit }' network.manifest.txt)"
case "${release_path}/${iso_name}" in
  releases/*/veldmuis-*.iso) ;;
  *) echo 'Unsafe artifact path in manifest' >&2; exit 1 ;;
esac
curl -fL -o "${iso_name}" \
  "https://downloads.veldmuislinux.org/iso/${release_path}/${iso_name}"
actual_sha256="$(sha256sum "${iso_name}" | awk '{ print $1; exit }')"
test "${actual_sha256}" = "${expected_sha256}"
```

Confirm the signing fingerprint and see [Security Policy](../SECURITY.md) for
the full verification flow.

## Live ISO Does Not Boot

Veldmuis media is UEFI-only. The ISO ships a systemd-boot UEFI boot path and no
legacy BIOS boot entry, so firmware or a virtual machine that boots in legacy
mode reports no bootable device.

Check the firmware settings:

- Disable legacy/CSM boot and Secure Boot.
- Boot the installation medium from its UEFI boot entry.

For a virtual machine, select UEFI (OVMF) firmware before the first start.
`development/create-arch-test-vm.sh` does this with `--boot uefi`.

### Root Prompt After Booting From Ventoy

Ventoy can start the live kernel from the ISO's systemd-boot entry even when
Ventoy itself was booted in legacy mode. In that mode Ventoy does not expose the
ISO as a virtual CD device, so the archiso initramfs cannot find it and stops at
a root prompt. The ACPI messages printed before that prompt are firmware
warnings, not the cause; do not disable ACPI.

Boot Ventoy in UEFI mode, keep it updated, and select the ISO from the UEFI
Ventoy entry. If the root prompt remains, write the ISO directly with `dd` or a
UEFI/GPT-capable writer as described in [Installing Veldmuis](installing.md).

From the root prompt, the boot parameters and visible filesystem UUIDs show
whether the initramfs can find the medium:

```sh
cat /proc/cmdline
ls /dev/disk/by-uuid
```

The `archisosearchuuid=` value in `/proc/cmdline` must appear in
`/dev/disk/by-uuid`.

## Live ISO Does Not Reach Graphics

Use the safe-graphics live boot entry. The live ISO includes a safe-graphics
entry with:

```text
nomodeset nouveau.modeset=0
```

If safe graphics works, include that fact in any issue report.

## Installer Fails

Installer logs are written to:

```text
/tmp/veldmuis-calamares-debug.log
/tmp/veldmuis-calamares-bootstrap.log
```

The live desktop's **Collect Installer Logs** action copies the installer logs,
journal, kernel messages, and block-device state to a mounted USB stick before
the session is rebooted.

The installer resolves every package from the repositories embedded in the
image, so it does not need networking. Check:

- The image booted from the medium it was written to, not a stale copy.
- The target disk is visible and not mounted unexpectedly.
- The live session clock is reasonable, which package signature checks use.
- The embedded repository verifies: `/opt/veldmuis/repo` and the
  `/etc/veldmuis/offline-install` marker must both be present.

If a failed or interrupted attempt hides the **Erase disk** choice, use the
**Reset Veldmuis Installer** desktop action. It unmounts leftover mounts, disables
foreign swap and volume groups, re-reads partition tables, and starts the
installer again.

To retry Arch mirror ranking in an installed system:

```sh
sudo systemctl start veldmuis-refresh-arch-mirrors.service
```

## Installer Package Compatibility

The installer resolves every package from the repositories embedded in the
image, so package names cannot drift between the image build and the install.
A name missing from the image is a build failure caught by the repository
validator before the ISO is produced, and a failing install reports it during
preparation instead of skipping it.

Only the current image is expected to install. Older images are replaced by
rebuilding, so download the current image if an install fails.

## Package Signature Or Keyring Errors

On an installed system, refresh package databases with a normal full update:

```sh
sudo pacman -Syu
```

If pacman reports keyring initialization or trust issues, repopulate the Arch
and Veldmuis keyrings:

```sh
sudo pacman-key --init
sudo pacman-key --populate archlinux veldmuis
sudo pacman-key --updatedb
```

Then retry:

```sh
sudo pacman -Syu
```

If this happens during installation, collect the Calamares bootstrap log instead
of running manual commands in the target root first.

## Installed System Does Not Boot

Veldmuis uses UEFI and systemd-boot.

From rescue media or a live environment, check:

```sh
bootctl status
ls -R /boot
ls /boot/loader/entries
```

If the installed system is mounted and you can chroot into it, refresh boot
entries:

```sh
sudo arch-chroot /mnt /usr/lib/veldmuis/veldmuis-kernel-install-sync
```

Entries are named `veldmuis-<pkgbase>.conf` and
`veldmuis-<pkgbase>-fallback.conf`. Check that `/boot` contains the expected
kernel, initramfs, and fallback files, for example:

```text
/boot/vmlinuz-linux
/boot/initramfs-linux.img
/boot/initramfs-linux-fallback.img
```

## Installed System Boots But Graphics Fail

Try a TTY:

```text
Ctrl+Alt+F3
```

Then complete a full update and rebuild initramfs:

```sh
sudo pacman -Syu
sudo mkinitcpio -P
sudo reboot
```

For NVIDIA 580xx systems, also check:

```sh
dkms status
sudo dkms autoinstall
```

See [NVIDIA 580xx Support](nvidia.md).

## Package Updates Fail

Avoid partial upgrades. Prefer:

```sh
sudo pacman -Syu
```

Do not install one package from updated repositories while leaving the rest of
the system behind unless you understand the dependency risk.

If mirror issues are suspected:

```sh
sudo systemctl start veldmuis-refresh-arch-mirrors.service
sudo pacman -Syu
```

## AppImage Reports Missing libfuse.so.2

Veldmuis installs the FUSE 2 compatibility runtime through `veldmuis-common`.
Systems installed before that dependency was added can install it with a full
system upgrade:

```sh
sudo pacman -Syu fuse2
```

Verify that the package and compatibility library are available:

```sh
pacman -Q fuse2
ldconfig -p | grep 'libfuse\.so\.2'
```

Then run the AppImage again.

## Optional Extras Are Missing

Optional applications are not part of the default desktop install.

Install them manually with:

```sh
sudo pacman -S discord
sudo pacman -S qbittorrent
sudo pacman -S veldmuis-sync
sudo pacman -S code github-cli
sudo pacman -S veldmuis-dotfiles
sudo pacman -S opencode
sudo pacman -S openai-codex
sudo pacman -S veldmuis-video-wallpaper
sudo pacman -S veldmuis-wallpaper-engine
```

Discord and qBittorrent are installed individually. There is no grouped gaming,
downloads, or development metapackage. Steam and Lutris are not offered.

The video wallpaper plugin is also optional. After installing it, restart
plasmashell so the new wallpaper type shows up in System Settings:

```sh
systemctl --user restart plasma-plasmashell.service
```

Wallpaper Engine wallpapers need a local Steam copy of Wallpaper Engine and its
workshop content; the plugin scans Steam libraries on its own. Scenes render
with the default Qt Quick backend, including on the NVIDIA 580xx driver. Do not
force `QSG_RHI_BACKEND=vulkan` for plasmashell: with this plugin it crashes the
shell. If a scene stays black right after installing, re-apply the wallpaper
once.

`veldmuis-discord-tray` is part of the default KDE desktop and applies its tray
icon at login and whenever Discord updates its app files. If it is not active
after installing Discord later, start the user units and restart Discord:

```sh
systemctl --user daemon-reload
systemctl --user start veldmuis-discord-tray.service veldmuis-discord-tray.path
```

Restart Discord after switching between light and dark colour schemes so it
reloads the matching icon.

Current optional groups are documented in [Package Composition](packages.md).

## What To Include In An Issue

Include:

- Veldmuis release tag or ISO name.
- Hardware or VM details.
- Installer graphics choice and extras choice.
- Whether the live safe-graphics entry works.
- `pacman -Q` output for relevant packages.
- Exact error messages.
- Installer logs for install failures.
- `dkms status` for NVIDIA failures.

Do not include secrets, private keys, account tokens, or private service URLs.
