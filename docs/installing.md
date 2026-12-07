# Installing Veldmuis

This guide covers the supported path for installing the current Veldmuis ISO
on an x86_64 system.

Veldmuis is a small Arch-based distribution project with a narrow support
scope. Read the requirements and limitations below, verify the ISO, and back up
important data before changing disk partitions.

## Requirements

- An x86_64 computer.
- UEFI firmware. BIOS and legacy boot are not supported.
- At least 8 GiB of RAM and 12 GiB of available storage. These are installer
  minimums; normal desktop use needs additional capacity.
- A working internet connection throughout installation.
- A USB drive or other bootable medium large enough for the ISO.
- A backup of any data that must survive repartitioning.

Secure Boot is not part of the current supported target. Veldmuis does not
currently ship a Microsoft-signed shim or support Secure Boot; disabling it in
the system firmware is required, not optional. The installer is a network
installer, so a working internet connection is required and there is no offline
image.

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

If the live session does not reach a graphical desktop, reboot and use the
safe-graphics entry. It starts the live system with:

```text
nomodeset nouveau.modeset=0
```

Safe graphics is a recovery path for the live environment, not a permanent
installed-system configuration.

## 4. Connect To The Network

Connect to a wired or wireless network in the live session before starting the
installer. Confirm that web pages or Arch mirrors are reachable.

The installer ranks Arch mirrors and downloads Arch packages while building the
target system. Installation requires network access.

Mirror ranking only selects where Arch packages are downloaded from. HTTPS is
used for the selected mirrors, and pacman still requires Arch package
signatures. Veldmuis repository databases additionally require signatures;
Arch's upstream-compatible configuration keeps database signatures optional.
If ranking fails, the installer uses the conservative Veldmuis fallback
mirrorlist; it does not disable package signature checks.

## 5. Run The Installer

Launch the Calamares installer from the live desktop. It guides you through:

1. Locale and keyboard settings.
2. Disk partitioning.
3. Graphics selection.
4. Optional application groups.
5. User, password, and computer-name creation.
6. A final summary before installation begins.

Review the summary carefully. The installer disables cancellation while it is
writing the target system.

### Partitioning

The default filesystem is ext4. An erase-disk install also creates a swap
partition sized for normal memory pressure, without hibernation support; the
swap choice remains editable and a hibernation-sized swap is still available.
The installer also exposes btrfs and XFS, LUKS2 encryption, and LVM.

For UEFI installations, the EFI system partition is mounted at `/boot`. The
configured minimum EFI partition size is 512 MiB and the recommended size is
1024 MiB.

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
| Steam | `steam` |
| Lutris | `lutris` |
| Discord | `discord` |
| qBittorrent | `qbittorrent` |
| Syncthing | `veldmuis-sync` (Syncthing, setup helper, Firefox bookmark) |
| Visual Studio Code | `veldmuis-development` (Visual Studio Code, GitHub CLI) |
| Dotfiles restore | `veldmuis-dotfiles` (chezmoi and the restore helper) |
| muis | `veldmuis-muis` (optional Veldmuis terminal) |
| opencode | `opencode` |
| Codex CLI | `openai-codex` |
| Video wallpapers | `veldmuis-video-wallpaper` |
| Wallpaper Engine | `veldmuis-wallpaper-engine` (needs a local Steam copy of Wallpaper Engine) |

Konsole is the default terminal and is always installed with the base desktop.
muis is optional and is added only when its row is selected.

Steam, Lutris, Discord, and qBittorrent are installed individually so each can
be removed on its own. There is no grouped gaming or downloads metapackage.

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
/tmp/veldmuis-calamares-skipped.log
```

`veldmuis-calamares-skipped.log` lists optional packages (graphics and Extras
rows) that the current repositories no longer provide. The install continues
without them instead of failing.

Keep the live session open while copying the logs to another drive or preparing
an issue. Do not publish secrets, account tokens, private keys, or private
service URLs.

See [Troubleshooting](troubleshooting.md) for network, boot, package-signature,
and graphics recovery steps. If the problem remains within the supported
scope, follow [Support](../SUPPORT.md) when opening an issue.
