# Installing Veldmuis

This guide covers the supported path for installing the current Veldmuis ISO
on an x86_64 system.

Veldmuis is a small Arch-based distribution project with a narrow support
scope. Read the requirements and limitations below, verify the ISO, and back up
important data before changing disk partitions.

## Requirements

- An x86_64 computer.
- UEFI firmware. BIOS and legacy boot are not supported.
- At least 4 GiB of RAM (8 GiB recommended) and 16 GiB of available storage.
  These are installer minimums; normal desktop use needs additional capacity.
- A USB drive of at least 8 GB. The current image is about 5 GB because it
  includes the live desktop and the embedded offline package repository.
- A backup of any data that must survive repartitioning.

Internet access is only needed for updates and online services after the
installation. The installer itself does not require a network connection.

Secure Boot is not part of the current supported target. Veldmuis does not
currently ship a Microsoft-signed shim or support Secure Boot; disabling it in
the system firmware is required, not optional. The image embeds a signed
repository with every package the installer can request, so installation works
with no network and no network interface.

## 1. Download And Verify The ISO

Download the public key, signed manifest, and detached signature:

```sh
curl -fL -o veldmuis.gpg \
  https://raw.githubusercontent.com/bornmanr/veldmuis/main/packages/veldmuis-keyring/veldmuis.gpg
curl -fL -o network.manifest.txt https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt
curl -fL -o network.manifest.txt.sig https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt.sig
gpg --show-keys --with-fingerprint veldmuis.gpg
gpgv --keyring ./veldmuis.gpg network.manifest.txt.sig network.manifest.txt
```

Confirm the fingerprint shown in [Security and verification](../SECURITY.md).
After the signature succeeds, download the immutable ISO named by the manifest
and verify its authenticated checksum:

```sh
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

A successful signature check and `test` command authenticate the release
metadata and verify the ISO bytes. Do not continue if either command fails.

## 2. Create The Bootable Medium

A graphical ISO writer such as KDE ISO Image Writer or Rufus can write the ISO
to a USB drive.

On Linux, identify the whole USB device carefully:

```sh
lsblk --paths --output NAME,SIZE,TYPE,MOUNTPOINTS,MODEL
```

Unmount any mounted partitions from that device, then write the ISO:

```sh
sudo dd if="${iso_name}" of=/dev/sdX bs=4M status=progress oflag=sync
```

Replace `/dev/sdX` with the whole USB device, not a partition such as
`/dev/sdX1`. This command overwrites the selected device. Confirm the device
path before running it.

Veldmuis media is UEFI-only. Do not write it for a legacy or CSM boot mode. If
Ventoy is used, boot Ventoy in UEFI mode and keep it updated; Ventoy in legacy
mode can start the live kernel but cannot supply the ISO to the initramfs.

## 3. Boot The Live Environment

1. Reboot and open the firmware boot menu.
2. Select the UEFI entry for the installation medium.
3. Start the normal Veldmuis live entry.

For a virtual machine, attach the ISO to a VM with UEFI (OVMF) firmware before
the first start. A VM created with legacy BIOS firmware cannot boot this media.

The live session carries the same KDE Plasma desktop the image installs, plus
Calamares and the smaller optional applications (the dotfiles helper and both
wallpaper plugins), so the desktop can be tried before anything is written to
disk.

If the live session does not reach a graphical desktop, reboot and use the
safe-graphics entry. It starts the live system with:

```text
nomodeset nouveau.modeset=0
```

Safe graphics is a recovery path for the live environment, not a permanent
installed-system configuration.

## 4. No Network Is Required

Connecting to a network in the live session is optional and only useful for
opening a captive portal, browsing, or checking notes online.

The package set is embedded in the image, so the installer needs no network:
every package comes from the signed repositories in `/opt/veldmuis/repo`.
There is no mirror ranking and no fallback to an internet mirror. Every package
signature and every embedded repository database is still verified.

The installed system receives the live Arch mirrorlist and the Veldmuis
repository configuration, so normal updates work after the first boot.

## 5. Run The Installer

The desktop **Veldmuis Installer** launcher runs a short pre-flight that
unmounts leftover mounts, swap and volume groups before starting Calamares. If
a previous attempt hides the **Erase disk** choice, use the **Reset Veldmuis
Installer** desktop action and start the installer again.

Launch the Calamares installer from the live desktop. It guides you through:

1. Locale and keyboard settings.
2. Disk partitioning.
3. Graphics selection.
4. Optional application groups.
5. User, password, and computer-name creation. The computer name is suggested
   as `veldmuis-<login>` and stays editable.
6. A final summary before installation begins.

Review the summary carefully. The installer disables cancellation while it is
writing the target system.

### Partitioning

The default filesystem is ext4. An erase-disk install also creates a swap
partition sized for normal memory pressure, without hibernation support; the
swap choice remains editable and a hibernation-sized swap is still available.
The installed system also enables a zram compressed swap device through
`zram-generator` (`zram-size = min(ram / 2, 4096)`). Hibernation requires a
hibernation-sized swap partition and manual resume configuration.
The installer also exposes btrfs and XFS, LUKS2 encryption, and LVM.

For UEFI installations, the EFI system partition is mounted at `/boot` with
`defaults,fmask=0133,dmask=0022`, giving directories mode 0755 and files mode
0644 so `bootctl`, `kernel-install`, and pacman permission checks work. The
configured minimum EFI partition size is 512 MiB and the recommended size is
1024 MiB. LUKS installs use the systemd initramfs hooks with `sd-encrypt`.

An erase-disk choice destroys the existing contents of the selected disk.
Manual partitioning can preserve existing partitions, but it requires a clear
understanding of mount points and the EFI system partition.

Dual-boot partitioning and integration with another operating system are
advanced configurations and are not part of the current support promise.
Back up the other operating system and its recovery keys before attempting
manual partitioning.

### Graphics

Choose the option that matches the target hardware:

| Installer choice | Intended stack |
| --- | --- |
| All open-source | Broad AMD, Intel, Nouveau, and VM support; the default |
| AMD / ATI open-source | Mesa and the AMD Vulkan stack |
| Intel open-source | Mesa and the Intel media and Vulkan stack |
| NVIDIA open-source | Mesa and Nouveau |
| NVIDIA 580xx DKMS | Veldmuis-packaged proprietary 580xx DKMS driver |

The NVIDIA 580xx path is optional, depends on DKMS and matching kernel headers,
and has a higher update risk on a rolling Arch base. Read
[NVIDIA 580xx support](nvidia.md) before selecting it.

### Optional Applications

The extras page adds optional applications. Each row installs exactly what it
lists, so an application you do not want is not pulled in:

| Selection | Installs |
| --- | --- |
| Discord | `discord` |
| qBittorrent | `qbittorrent` |
| Syncthing | `veldmuis-sync` (Syncthing, setup helper, optional Firefox bookmark) |
| Visual Studio Code | `code`, `github-cli` |
| Dotfiles restore | `veldmuis-dotfiles` (chezmoi and the restore helper) |
| opencode | `opencode` |
| Codex CLI | `openai-codex` |
| Video wallpapers | `veldmuis-video-wallpaper` |
| Wallpaper Engine | `veldmuis-wallpaper-engine` (needs a local Steam copy of Wallpaper Engine) |

Konsole is the default terminal and is always installed with the base desktop.

Discord and qBittorrent are installed individually so each can be removed on
its own. There is no grouped gaming, downloads, or development metapackage.
Steam and Lutris are not offered.

The Discord tray icon overlay (`veldmuis-discord-tray`) is part of the default
KDE desktop and applies automatically if Discord is installed later.

Claude Code is not offered yet: it is AUR-only and its license does not allow
Veldmuis to redistribute a built package.

These applications can also be installed later. They are not required for the
base desktop.

## 6. Finish And Reboot

Wait for Calamares to report that installation has completed. Close the
installer or select its reboot option, remove the installation medium when
prompted, and boot the installed system.

After the first login, perform a full system update:

```sh
sudo pacman -Syu
```

Veldmuis is rolling release. A newer dated ISO does not normally require an
existing installation to be reinstalled. See [Updating Veldmuis](updating.md)
for the normal update policy.

## If Installation Fails

Installer logs are written to:

```text
/tmp/veldmuis-calamares-debug.log
/tmp/veldmuis-calamares-bootstrap.log
```

The live desktop's **Collect Installer Logs** action copies the installer logs,
journal, kernel messages, and block-device state to a mounted USB stick before
the live session is rebooted. You can also keep the live session open while
copying the logs to another drive. Do not publish secrets, account tokens,
private keys, or private service URLs.

See [Troubleshooting](troubleshooting.md) for boot, package-signature, and
graphics recovery steps. If the problem remains within the supported scope,
follow [Support](../SUPPORT.md) when opening an issue.
