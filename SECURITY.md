# Security Policy

This document describes the public trust, verification, and vulnerability-
reporting model for Veldmuis Linux.

## Official Sources

Use only these project-controlled sources for downloads, source, releases, and
support:

- Website: https://veldmuislinux.org/
- Source, issues, and releases: https://github.com/bornmanr/veldmuis
- Package repository: https://packages.veldmuislinux.org/
- ISO releases: https://downloads.veldmuislinux.org/iso/

Veldmuis does not currently have official outside affiliations, community
platforms, fundraising pages, or alternate download mirrors.

A Discord community is planned, and a Twitter/X account is being prepared. No
official invite or handle has been published yet. Until a channel is listed in
this document, treat similarly named accounts, download pages, mirrors, and
direct messages as unofficial. Do not provide signing keys, passwords, or
recovery material through them.

The project is maintained by Ruanne Bornman. The maintainer's personal site
(https://ruannebornman.com/) identifies the maintainer and links to this
repository, but it is not a download channel. Project trust is carried by the
signed release workflow described below, not by any individual's reputation.

## Current Signing Key

The current Veldmuis release signing key is packaged in
`packages/veldmuis-keyring`.

```text
UID:                    Veldmuis Linux Release <veldmuis@veldmuislinux.org>
Primary fingerprint:    022A 2A63 9A21 666F 1F48  BD5E BD3E AF48 5786 AAEF
Signing subkey:          E76D 738D 74AA 940D 429B  D9F5 BC27 E50C B16F 2302
Created:                 2026-03-21
Expires:                 2031-03-20
```

The public key is available from two official distribution paths:

- Repository source: `packages/veldmuis-keyring/veldmuis.gpg`
- Installed/live systems: `/usr/share/pacman/keyrings/veldmuis.gpg`

The packaged keyring also contains `veldmuis-trusted` and `veldmuis-revoked`.
Confirm the primary fingerprint above when obtaining the key for the first
time.

## What Is Signed

The release and package workflows sign:

- Veldmuis package files in `veldmuis-core` and `veldmuis-extra`.
- Pacman repository databases for both Veldmuis repositories.
- The embedded `veldmuis-offline` repository database used by the installer
  image. Official Arch packages in that repository keep their upstream
  signatures and are verified against one frozen Arch Linux Archive snapshot at
  image build time.
- The release manifest that authenticates the ISO checksum, release commit,
  immutable artifact path, package inventory, SPDX SBOM, build inputs, and
  the NVIDIA recipe manifest.

The manifest has a detached OpenPGP signature. The ISO does not have a separate
detached signature; its SHA-256 digest is authenticated by the signed manifest.

The signed manifest is the release trust anchor. Release tags are created by the
hosted workflow and are not separately GPG-signed; verify the manifest
signature, not the tag object.

## Verify The Current ISO

First obtain the public key from the source repository and confirm its
fingerprint:

```sh
curl -fL -o veldmuis.gpg \
  https://raw.githubusercontent.com/bornmanr/veldmuis/main/packages/veldmuis-keyring/veldmuis.gpg
gpg --show-keys --with-fingerprint veldmuis.gpg
```

Download and authenticate the current manifest before selecting the ISO:

```sh
curl -fL -o network.manifest.txt \
  https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt
curl -fL -o network.manifest.txt.sig \
  https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt.sig
gpgv --keyring ./veldmuis.gpg network.manifest.txt.sig network.manifest.txt
```

After a successful signature check, use the immutable release path named by the
manifest:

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

This flow treats the signed channel manifest as the publication marker. The
verified manifest directs the download to release-specific immutable objects.
The `network` channel name is retained for compatibility; the current single
installer image is offline-capable and embeds every package it installs.

## Verify A Historical Release

Releases produced by the current workflow retain the signed manifest, detached
signature, checksum, package inventory, SPDX SBOM, build inputs, and the
NVIDIA recipe manifest. Their release notes link to the immutable ISO on the
download origin. Older releases may predate signed release manifests.

For a historical release:

1. Confirm the release tag uses the documented date format.
2. Download the manifest and `.manifest.txt.sig` assets.
3. Verify the signature with the Veldmuis public key.
4. Confirm `release_tag=` matches the release and `release_sha=` matches the
   tagged commit.
5. If the release is still current, download the ISO from `release_path=` and
   verify it against `sha256=`.

After a new installer release is published and its channel is verified, the
publication workflow removes older release-specific objects. Historical tags,
signed manifests, checksums, and other authenticated metadata remain on the
corresponding GitHub release. Release-specific paths are never reused. The ISO
bytes themselves are not retained; a historical release remains verifiable as
signed metadata, but its ISO object is not available from the public origin.

## Package Repository Trust

Installed systems use `veldmuis-release` for repository configuration and
`veldmuis-keyring` for pacman trust data. Veldmuis repositories require trusted
signatures on both packages and repository databases:

```ini
[veldmuis-core]
SigLevel = Required DatabaseRequired
Include = /etc/pacman.d/veldmuis-mirrorlist

[veldmuis-extra]
SigLevel = Required DatabaseRequired
Include = /etc/pacman.d/veldmuis-mirrorlist
```

The live ISO and Calamares bootstrap use the same Veldmuis-specific policy.
The bootstrap resolves every package from local `file://` repositories embedded
in the image (`veldmuis-core`, `veldmuis-extra`, and `veldmuis-offline`), and
verifies all three signed databases before syncing them. The live image and
installer pacman configurations set `LocalFileSigLevel = Required`. Installed
systems use the network Veldmuis repositories and Arch mirrors; their
`/etc/pacman.conf.d/veldmuis.conf` include also sets
`LocalFileSigLevel = Required`, so `pacman -U` rejects unsigned local packages.
Arch repositories retain their upstream-compatible database-signature policy.
Pacman checks package and repository signatures automatically under this
policy; do not bypass it with `SigLevel = Never` or an untrusted replacement
keyring.

Arch repositories keep `DatabaseOptional` because Arch does not publish signed
repository databases. Arch package signatures are still required, so a
compromised mirror or HTTPS path can select older, validly signed packages but
cannot inject an unsigned package. Veldmuis repositories require both package
and database signatures.

## Vendored NVIDIA Packages

The NVIDIA 580xx packages are built from recipes vendored under
`packages/nvidia-580xx-src`, validated as package artifacts, and then signed
into the Veldmuis package repository. The release build records the recipe
content hashes and pre-build source-input hashes in its NVIDIA-input and
build-input manifests.

The NVIDIA build stage does not receive the signing key. Signing happens later in
a network-disabled stage after artifact validation. A scheduled drift watcher
compares the vendored recipes against the upstream AUR repositories and opens a
pull request when they differ. See
[NVIDIA 580xx Package Flow](development/nvidia-580xx-package-flow.md) and
[NVIDIA 580xx Support](docs/nvidia.md).

## Key Operations

The current primary key is not replaced for routine package or image releases.
Normal signing uses its signing subkey. The helpers under
`development/key-rotation/` are limited to encrypted backup, verify/restore,
and signing-subkey export; they do not generate, delete, revoke, or replace
keys. See the [signing-key operations runbook](development/key-rotation/README.md).

## Release Signing Model

The release and package-refresh workflows run from `main`. A change merged to
`main` can be rebuilt, signed, and published by the scheduled package refresh
without a separate approval step. The protected `release` environment is
restricted to protected branches; the current solo-maintainer model relies on
branch protection and the maintainer's merge decision as the publication gate.
This is a deliberate trade-off, not an unreviewed default.

## Report A Vulnerability

Submit sensitive reports through the repository's private vulnerability form:

```text
https://github.com/bornmanr/veldmuis/security/advisories/new
```

Do not put exploit details, signing material, non-public service information,
or malicious-package samples in a public issue. Public issues are suitable for
non-sensitive security improvements and already-public defects only.

Please include affected versions, impact, reproduction details, and a safe way
to validate the report. The project aims to acknowledge a private report as
soon as practical — within seven days when possible. Investigation and
remediation time depends on severity and maintainer availability; this is a
coordination target, not a commercial service-level guarantee. The reporter
will be told when public disclosure is appropriate.

There is currently no separately published project PGP key or alternate
encrypted reporting address. Use the private GitHub form rather than sending
sensitive material to an address or account found elsewhere.

For suspected signing-key compromise or a malicious package, the maintainer
will preserve evidence, stop affected publication paths, identify the last
known-good release and repository state, revoke or replace affected signing
material where necessary, publish a security notice through official sources,
and provide explicit recovery instructions before normal publication resumes.

## Current Limitations

- The image's installed package closure comes from one dated Arch Linux Archive
  snapshot, recorded in the embedded offline build record. Native package build
  dependencies and the live-filesystem build environment still use current Arch
  repositories, so byte-for-byte ISO rebuilds are not currently guaranteed.
- The builder image is resolved from a floating `archlinux:base-devel` tag at
  build time. The resolved digest is recorded, but the full builder package set
  is not pinned.
- The SPDX document is a package inventory. It records package names, versions,
  and source repositories, with `NOASSERTION` for licenses and download
  locations; it is not a full source or license audit.
- The NVIDIA 580xx path depends on vendored third-party package recipes and
  NVIDIA's proprietary driver archives.
- Build-input manifests authenticate the recorded refs, source hashes, and build
  metadata; they do not constitute a source audit or a byte-for-byte
  reproducibility guarantee.
- Veldmuis is a small project with a narrow support scope, not a general-purpose
  commercial Linux distribution.
