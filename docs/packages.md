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
zram-generator
```

`veldmuis-base` also installs `/etc/systemd/zram-generator.conf`, which
configures a compressed RAM swap device with
`zram-size = min(ram / 2, 4096)` and zstd compression. The installer still
creates a small disk swap partition by default; hibernation requires a
separately sized swap partition and manual resume configuration.

`veldmuis-common` adds common CLI and user-facing basics:

```text
fuse2
bash-completion
konsole
veldmuis-skemer
nano
man-db
less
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
noto-fonts-cjk
```

`fuse2` provides the legacy `libfuse.so.2` runtime required by many AppImages.
Bash is the default interactive shell configured by the installer. `man-db`
and `less` provide manual pages and the default pager; `noto-fonts-cjk`
provides Chinese, Japanese, and Korean glyph coverage. `base-devel` is not part
of the default install; install it with pacman when building AUR packages or
running `makepkg`.

## Boot Policy

`veldmuis-boot` defines the UEFI/systemd-boot policy. It depends on:

```text
systemd
efibootmgr
```

It also installs a pacman hook and helper that refresh Veldmuis systemd-boot
entries after kernel package transactions. The helper writes one entry per
installed kernel (including `linux-lts`) plus a fallback entry, generates a
missing or stale fallback initramfs with `mkinitcpio -S autodetect`, and keeps
an existing user-selected `default` in `loader.conf`.

The installer configures `mkinitcpio` with the systemd hook set: `systemd`,
`autodetect`, `microcode`, `kms`, `modconf`, `block`, `keyboard`,
`sd-vconsole`, `filesystems`, and `fsck`, plus `sd-encrypt` for encrypted
roots and `resume`/`openswap` when applicable. The kernel command line
therefore carries `systemd.machine_id=` for the systemd initramfs.

## Display Manager

`veldmuis-displaymanager` currently uses Plasma Login Manager:

```text
veldmuis-base
plasma-login-manager
polkit
veldmuis-branding
```

The package ships `/usr/lib/plasmalogin/defaults.conf` with the default session
and wallpaper; Plasma Login Manager reads it and lets `/etc/plasmalogin.conf`
override it. The install script disables legacy `greetd.service` and
`sddm.service` units and enables `plasmalogin.service`.

## KDE Desktop

`veldmuis-desktop-kde` defines the KDE Plasma runtime and desktop integration.
`veldmuis-apps` defines the bundled GUI applications, and `veldmuis-desktop`
depends on both so the default install is unchanged. Removing an application
from `veldmuis-apps` leaves `veldmuis-desktop-kde` installed.

`veldmuis-desktop-kde` includes:

- Plasma desktop and workspace packages.
- KDE settings, lock screen, display, network, Bluetooth, and power tools.
- KDE and Qt image/thumbnail support, `udisks2`, and Breeze/Breeze GTK
  integration.

`veldmuis-apps` includes:

- Firefox.
- Dolphin, Ark, Kate, Gwenview, Okular, Spectacle, Filelight, KCalc,
  Partition Manager, and Plasma System Monitor.

Current non-defaults:

- Discover and Flatpak are not in the default desktop package set.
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
live session and every default install. The deprecated `muis` terminal was
removed from Veldmuis, so the default terminal does not require WebKitGTK; that
dependency remains in the default install through the Skemer updater. Users who
want a different terminal can remove Konsole after switching
`TerminalApplication` or install another terminal with pacman.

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
| Syncthing | `veldmuis-sync` (Syncthing, setup helper; Firefox integration optional) |
| Visual Studio Code | `code`, `github-cli` |
| Dotfiles restore | `veldmuis-dotfiles` |
| opencode | `opencode` |
| Codex CLI | `openai-codex` |
| Video wallpapers | `veldmuis-video-wallpaper` |
| Wallpaper Engine | `veldmuis-wallpaper-engine` |

`code` is the proprietary Visual Studio Code package from the Arch
repositories; it is not the open-source Code - OSS build. There is no
development, gaming, or downloads metapackage, so each Extras row installs its
packages directly. Steam and Lutris are not offered.

`veldmuis-sync` depends on:

```text
bash
syncthing
```

Firefox is an optional dependency: `veldmuis-sync` installs a policy file at
`/etc/firefox/policies/policies.json` with a Veldmuis-folder bookmark for the
local UI at `http://127.0.0.1:8384/`, used whenever Firefox is installed, but
installing `veldmuis-sync` does not pull Firefox by itself.

`veldmuis-sync` is opt-in. The policy file is owned by the package and removed
with it; it does not edit Firefox or `/etc/hosts` files owned by other packages.
The setup helper configures the Syncthing user service without adding a hosts
alias. Users who do not install the group are not affected.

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

## Discord Tray Icon

`veldmuis-discord-tray` replaces Discord's tray artwork with one static
Veldmuis-styled Clyde icon for every Discord tray state (idle, connected,
speaking, muted, deafened, and unread). Discord keeps its own state logic; all
six state files just contain the same image, so the icon no longer changes or
shows the large green connected/speaking orbs.

The package ships with the default KDE desktop (`veldmuis-desktop-kde`), not
with the optional Discord row. It stays idle until Discord's configuration
directory exists, so a Discord client installed later still gets the overlay
the next time it starts. The overlay has dark-scheme (white) and light-scheme
(dark) variants and picks one from the active KDE colour scheme's window
background. It ships a systemd user path unit that re-applies the icon when
Discord installs an app update or when the KDE colour scheme changes. Because
Discord loads its tray icon only at startup, a colour-scheme change made while
Discord is running takes effect after Discord restarts.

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
`veldmuis-extra`. It depends on `veldmuis-proton`, which provides the optional
`Proton - Veldmuis` Steam compatibility tool for games affected by the Wine
LMDB shader-cache mapping bug. See [NVIDIA 580xx Support](nvidia.md).

## Infrastructure Packages

Installer, release, keyring, and repository infrastructure packages include:

- `calamares`
- `veldmuis-calamares-config`
- `veldmuis-keyring`
- `veldmuis-lsb-release`
- `veldmuis-mirrorlist`
- `veldmuis-release`

`veldmuis-release` owns `/etc/os-release`, `/etc/veldmuis-release`, and the
Veldmuis pacman repository include file. The include also sets
`LocalFileSigLevel = Required`, so `pacman -U` rejects unsigned local packages
on installed systems.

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
  Syncthing, Visual Studio Code with GitHub CLI, dotfiles restore, opencode,
  Codex CLI, video wallpapers, and Wallpaper Engine.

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
