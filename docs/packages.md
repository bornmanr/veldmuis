# Package Composition

Veldmuis uses pacman metapackages to define most of the install composition.
Many Veldmuis packages intentionally have empty `package()` bodies because their
dependency lists are the product: they describe what gets installed together.

The package build order is defined in:

```text
development/package-manifest.sh
```

## Repository Split

Veldmuis currently builds two package repositories:

- `veldmuis-core`
  Native Veldmuis packages and the Calamares package used by the installer.
- `veldmuis-extra`
  Optional NVIDIA 580xx support packages, the vendored NVIDIA artifacts, and
  optional desktop add-ons (the video wallpaper and Wallpaper Engine plugins)
  that are not part of the default install.

Installed systems receive repository configuration from `veldmuis-release`.

## Default Install Target

The installer default target is:

```text
veldmuis-desktop
```

`veldmuis-desktop` currently depends on:

```text
veldmuis-common
veldmuis-boot
veldmuis-displaymanager
veldmuis-desktop-kde
veldmuis-multimedia
veldmuis-branding
```

## Base And Common Packages

`veldmuis-base` defines the minimal bootable/networked base:

```text
base
btrfs-progs
dosfstools
linux
linux-firmware
mkinitcpio
networkmanager
sudo
veldmuis-release
xfsprogs
```

`veldmuis-common` adds common CLI and user-facing basics:

```text
fuse2
bash-completion
konsole
veldmuis-skemer
nano
git
openssh
curl
wget
unzip
zip
htop
btop
noto-fonts
noto-fonts-emoji
```

`fuse2` provides the legacy `libfuse.so.2` runtime required by many AppImages.
Bash is the default interactive shell configured by the installer. `muis` is
optional and is not part of `veldmuis-common`.

## Boot Policy

`veldmuis-boot` defines the UEFI/systemd-boot policy. It depends on:

```text
systemd
efibootmgr
```

It also installs a pacman hook and helper that refresh Veldmuis systemd-boot
entries after kernel package transactions.

## Display Manager

`veldmuis-displaymanager` currently uses Plasma Login Manager:

```text
veldmuis-base
plasma-login-manager
polkit
veldmuis-branding
```

The install script disables legacy `greetd.service` and `sddm.service` units
and enables `plasmalogin.service`.

## KDE Desktop

`veldmuis-desktop-kde` defines the default KDE Plasma desktop and default GUI
applications.

Current highlights include:

- Plasma desktop and workspace packages.
- KDE settings, lock screen, display, network, Bluetooth, and power tools.
- Firefox.
- Dolphin, Ark, Kate, Gwenview, Okular, Spectacle, Filelight, Partition
  Manager, and Plasma System Monitor.
- KDE and Qt image/thumbnail support.
- Breeze and Breeze GTK integration.

Current non-defaults:

- Discover and Flatpak are not in the default KDE package set.
- Discord and qBittorrent are installed individually when selected.
- Syncthing is optional through `veldmuis-sync`.
- Steam and Lutris are not offered.
- Yakuake and Spice guest tools are not in the default KDE package set.

Veldmuis does not force a CPU governor or a PowerDevil dim/suspend policy. On
first boot, `veldmuis-power-profile.service` sets the
`power-profiles-daemon` profile to `performance` once; after that the user
controls the profile and PowerDevil settings in System Settings.

## Multimedia

`veldmuis-multimedia` provides the default audio/video stack:

```text
pipewire
wireplumber
pipewire-pulse
plasma-pa
mpv
strawberry
```

It also installs the Veldmuis `mpv` configuration.

## Live Wallpapers

`veldmuis-video-wallpaper` is an optional Plasma 6
wallpaper plugin that plays local video files on the desktop and lock screen.
It is installed only when the installer's Extras page selects **Video
wallpapers**, or later with pacman.

The plugin appears as a wallpaper type in System Settings and needs no daemon,
no Vulkan driver, and no Wallpaper Engine install. It depends on
`qt6-multimedia` and `qt6-multimedia-ffmpeg`, so codec support matches the rest
of the Plasma stack. Wallpaper Engine video-type wallpapers are ordinary `.mp4`
files and can be used by pointing the plugin at them directly.

Plasma loads wallpaper plugins when plasmashell starts. After installing the
package, restart the shell or log out and back in:

```sh
systemctl --user restart plasma-plasmashell.service
```

The default install does not use it: `veldmuis-branding` keeps the static
Veldmuis Dawn wallpaper, including on the login screen.

`veldmuis-wallpaper-engine` is a separate opt-in package for Wallpaper Engine
content. It renders scene, video, and web wallpapers from a local Steam library,
detects Steam installations in standard, Flatpak, and Snap locations, and
follows the Wallpaper Engine profile when asked to. Veldmuis ships no Wallpaper
Engine assets: scene and web wallpapers come from the user's own Steam copy of
Wallpaper Engine, and a Vulkan driver is required for scene rendering.

Both plugins are optional and independent. The installer's Extras page adds them
only through the **Video wallpapers** and **Wallpaper Engine** rows, and both can
be removed with pacman.

## Terminal

`veldmuis-common` ships `konsole`, the familiar KDE terminal, as the default
terminal. `kdeglobals` sets `TerminalApplication=konsole`, so "Open Terminal",
the taskbar launcher, and the Calamares installer use it. Konsole is part of the
live session and every default install.

`muis`, the Veldmuis terminal, is optional. The Calamares Extras page installs
`veldmuis-muis` only when it is selected, and the package can also be installed
later with pacman.

`veldmuis-muis` repackages the prebuilt binaries from the latest signed muis
GitHub release. `development/resolve-muis-release.sh` verifies the release
signature against the vendored key in `development/muis-keyring/` before pinning
the version. The scheduled `muis Release Watch` workflow runs that resolver and
opens a pull request when the pin changes; the pull request is opened with the
`VELDMUIS_SYNC_TOKEN` repository secret (a fine-grained PAT with Contents and
Pull requests read/write access) instead of the workflow token, so its
pull-request checks run without an approval prompt. Merging it triggers the
package refresh, which rebuilds and publishes.
`development/check-package-repo-refresh.sh` compares the pinned recipe against
the published `muis_version` to decide when to publish.

## Updater

Veldmuis uses Skemer as its updater. `veldmuis-skemer` repackages the signed
Skemer release and installs `skemer`, the privileged `skemer-helper`, the
D-Bus/polkit files, the desktop entry, and the `veldmuis-update` symlink.

The package is part of `veldmuis-common` and the installer base package set, so
every default install includes it. The live session removes the Skemer autostart
entry so the updater does not run during installation. The `Skemer Release Watch` workflow verifies a release against the vendored key in
`development/skemer-keyring/`, then opens a pull request that pins the version
and checksum in `packages/veldmuis-skemer/PKGBUILD`; merging it triggers the
package refresh.

`libalpm.so` is pinned in the package so a prebuilt Skemer is only installed
against a compatible pacman ABI. The Skemer repository's `libalpm ABI Watch`
opens an issue when Arch moves to a new soname.

## Branding

`veldmuis-branding` owns Veldmuis visual defaults and KDE configuration assets,
including wallpaper, KDE defaults, wallet defaults, and the Plasma desktop
layout package.

KWallet is disabled by default through `/etc/xdg/kwalletrc`. Veldmuis expects
secret storage to be handled by `gpg-agent`/`ssh-agent`; users who prefer
KWallet can enable it in System Settings. The disabled default is intentional
so that a missing or locked wallet does not block login or prompt unexpectedly.

## Optional Application Groups

Optional applications are installed only when selected in the installer or
installed manually later. The installer offers them per application so each
can be removed independently.

Installer Extras rows:

| Selection | Installs |
| --- | --- |
| Discord | `discord` |
| qBittorrent | `qbittorrent` |
| Syncthing | `veldmuis-sync` |
| Visual Studio Code | `code`, `github-cli` |
| Dotfiles restore | `veldmuis-dotfiles` |
| muis | `veldmuis-muis` |
| opencode | `opencode` |
| Codex CLI | `openai-codex` |
| Video wallpapers | `veldmuis-video-wallpaper` |
| Wallpaper Engine | `veldmuis-wallpaper-engine` |

`code` is the proprietary Visual Studio Code package from the Arch
repositories; it is not the open-source Code - OSS build. There is no
development, gaming, or downloads metapackage, so each Extras row installs its
packages directly. Steam and Lutris are not offered.

`veldmuis-sync`:

```text
bash
firefox
syncthing
```

`veldmuis-sync` also installs Syncthing user-service integration, a setup
helper, and a one-time editable Firefox bookmark for the local Syncthing UI.

`veldmuis-sync` is opt-in. When installed, its install script adds a
`syncthing.localhost` alias to `/etc/hosts` and adds the Firefox bookmark. Those
changes are not reverted when the package is removed, and a Firefox update may
overwrite the bookmark. Users who do not install the group are not affected.

`veldmuis-dotfiles`:

```text
chezmoi
git
openssh
```

`veldmuis-dotfiles` installs `chezmoi` and the `veldmuis-dotfiles` helper plus a
**Restore Dotfiles** desktop entry. It is opt-in, embeds no repository, and
applies nothing until the user runs the helper. See
[Restoring dotfiles](dotfiles.md).

## Graphics Choices

Graphics package selection is handled by the Calamares bootstrap, not by the
default KDE metapackage alone.

Current choices:

- `all-open-source`
- `amd-open-source`
- `intel-open-source`
- `nvidia-open-source`
- `nvidia-580xx-dkms`

The NVIDIA 580xx choice installs `veldmuis-nvidia-legacy` from
`veldmuis-extra`. See [NVIDIA 580xx Support](nvidia.md).

## Infrastructure Packages

Installer, release, keyring, and repository infrastructure packages include:

- `calamares`
- `veldmuis-calamares-config`
- `veldmuis-keyring`
- `veldmuis-lsb-release`
- `veldmuis-mirrorlist`
- `veldmuis-release`

`veldmuis-release` owns `/etc/os-release`, `/etc/veldmuis-release`, and the
Veldmuis pacman repository include file.

`veldmuis-keyring` owns the Veldmuis pacman keyring files.

`veldmuis-mirrorlist` owns the Veldmuis mirrorlist and Arch mirror refresh
tooling.

## Installer Package Flow

The Calamares bootstrap starts with:

```text
veldmuis-desktop
veldmuis-skemer
```

It then adds:

- CPU microcode for detected AMD or Intel CPUs.
- All firmware split packages included in the embedded closure; vendor
  detection is not used.
- The selected graphics package set.
- Optional applications selected from the Extras page: Discord, qBittorrent,
  Syncthing, Visual Studio Code with GitHub CLI, dotfiles restore, muis,
  opencode, Codex CLI, video wallpapers, and Wallpaper Engine.

Current ISO behavior: the image embeds the Veldmuis repositories and a signed
repository of official Arch packages, and the installer resolves everything
from those local sources. No package is fetched during installation.

## Package Map Data

`development/generate-package-map.py` reads the package manifest, PKGBUILDs,
installer package sets, Extras and graphics QML/configuration, and the archiso
package lists to write `docs/package-map.json`. The website loads that file from
`main` at runtime, so package changes update the map without editing the page
by hand. Run the generator and commit the result after changing those inputs;
repository checks reject stale data.
