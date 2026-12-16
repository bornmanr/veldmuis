# Architecture

Veldmuis is organized around four build outputs:

- Native Veldmuis packages from `packages/`.
- Signed pacman repositories under `repos/`.
- A live/install ISO from `archiso/veldmuis/`.
- Immutable ISO releases with signed metadata, package inventories, and SPDX
  SBOMs.

## Package Layer

The package list is defined in `development/package-manifest.sh`.

`veldmuis-core` contains the native Veldmuis packages and the Calamares package
used by the installer. `veldmuis-extra` contains the NVIDIA legacy metapackage
plus the NVIDIA 580xx artifacts built from the vendored package recipes.

Most desktop policy packages are metapackages. They intentionally carry little
or no payload; their dependency lists define the install composition. Packages
with real payloads include release files, keyring files, mirror tooling, boot
hooks, installer configuration, multimedia defaults, Syncthing integration, and
branding assets.

`veldmuis-release` installs `/etc/os-release`, which takes precedence over
`/usr/lib/os-release` under `os-release(5)`. The `/usr/lib/os-release` file
remains the Arch `filesystem` file; tools should read `/etc/os-release` first.

## Repository Layer

`development/build-local-repo.sh` copies the latest built packages into:

```text
repos/
  veldmuis-core/os/x86_64/
  veldmuis-extra/os/x86_64/
  manifests/
```

Package files and repository databases are signed with the Veldmuis release
signing key. The public package repository is published by
`development/publish-r2-package-repo.sh` and exposed through:

```text
https://packages.veldmuislinux.org/
```

Installed systems receive Veldmuis repository configuration from the
`veldmuis-release` package. The Veldmuis repository sections require trusted
signatures on both packages and repository databases.

## ISO Layer

`development/build-archiso.sh` points `mkarchiso` at the current local `repos/`
tree so the live packages are resolved from the signed Veldmuis repositories
during the build. It then embeds every repository the installer uses under
`/opt/veldmuis/repo` and writes the `/etc/veldmuis/offline-install` marker. The
live environment carries the desktop the image installs, so the browser, the
file manager and the partition manager are available before anything is written
to disk.

The ISO profile is UEFI-only and uses systemd-boot loader entries. Calamares
resolves every package from those embedded repositories, so an installation
needs no network and no network interface.

## Installer Layer

Calamares configuration lives under `packages/veldmuis-calamares-config/`.

During installation, `veldmuis-calamares-bootstrap.sh` prepares a temporary
pacman configuration, initializes Arch and Veldmuis keyrings, and installs the
selected package stack into the target root with pacman. It runs as several
Calamares jobs (`prepare`, `base`, `graphics`, `extras`, `finalize`). Each job
is driven by the `veldmuis-bootstrap` Python module, which resolves the phase's
packages first and then reports progress from the target package cache and the
target pacman log, so the progress bar follows downloaded and installed bytes
instead of moving only at job boundaries.

The `prepare` phase synchronizes the target package databases once, and every
phase reuses them. It also validates the full package list of each install
phase before anything is copied or installed. All firmware split packages are
installed; vendor detection is not used, because the image carries every one
of them and skipping absent vendors left `linux-firmware` with missing
dependencies in the installed package database.

The default target package is:

```text
veldmuis-desktop
```

Installer choices can add graphics-specific packages and optional applications
such as Steam, Lutris, Discord, qBittorrent, Syncthing, Visual Studio Code,
dotfiles restore, opencode, and Codex CLI.

The shared selection definition is
`packages/veldmuis-calamares-config/installer-package-sets.sh`.

## Release Layer

The package repository has its own workflow. Scheduled and manual
installer releases resolve an exact `main` commit, build in isolated Arch
containers, and create authenticated release metadata in a network-disabled
signing stage. They publish release-specific ISO objects before advancing the
small network channel document.

GitHub releases keep release notes, the signed manifest and signature,
checksum, package inventory, SPDX SBOM, build inputs, and NVIDIA recipe content
hashes.
The current channel paths are:

```text
https://downloads.veldmuislinux.org/iso/channels/network.json
```

Channel manifests point users to immutable artifacts under
`iso/releases/TAG/`. Channel JSON and signed-manifest objects are small mutable
pointers; release-specific paths are never reused. Bucket-level CORS is
configured separately in the Cloudflare dashboard, while the release
workflows retain object-scoped write access.

See [Release Process](release.md) for the full public release policy.
