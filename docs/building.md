# Building Packages And ISOs

This guide documents the current build flow. It is intended for maintainers and
reviewers who want to understand or reproduce the repository behavior.

## Current Build Model

Veldmuis builds in these stages:

1. Build native packages from `packages/`.
2. Build NVIDIA 580xx artifacts from the vendored recipes.
3. Sign packages and repository databases into local pacman repositories.
4. Build the signed offline installer repository from one dated Arch snapshot.
5. Build an archiso image using the signed local repositories and embed them.
6. Generate and sign release metadata for release builds.
7. Publish package and ISO artifacts from CI workflows.

The package order is defined in:

```text
development/package-manifest.sh
```

## Host Expectations

Use an Arch Linux environment for local builds. The scripts assume Arch tools
and package names.

Common local build tools include:

```text
base-devel
git
gnupg
pacman-contrib
repo-add
docker
archiso
rsync
squashfs-tools
```

Some packages, such as Calamares, need additional build dependencies. The CI
builder image installs the expected dependency set in
`development/run-ci-arch-builder.sh`.

## Important Reproducibility Notes

Local package builds currently use:

```text
makepkg --nodeps -f
```

That is intentional in the current scripts because the CI builder prepares
build dependencies ahead of time. It also means a clean host must install the
required build dependencies before running local package builds.

Current reproducibility limits:

- Native package build dependencies and the live-filesystem build environment
  are not yet pinned to an Arch Linux Archive snapshot.
- Native package build dependencies are prepared by the host or CI image.
- NVIDIA 580xx packages build from recipes vendored under
  `packages/nvidia-580xx-src`. Upstream recipe drift is reported by the
  scheduled `NVIDIA Recipe Watch` workflow; syncing is a manual commit.
- The image embeds the Arch package closure it installs, resolved from one
  dated Arch Linux Archive snapshot at build time. The snapshot date is
  recorded in `repos/manifests/veldmuis-offline-build.txt` and embedded in the
  image.

The remaining reproducibility roadmap is to pin native build dependencies and
the live filesystem to the same dated Arch snapshot, pass that date through the
package and ISO workflows, and validate a clean rebuild against the recorded
inputs before signing.

## Build Native Packages

Build the full package set:

```sh
./development/build-all-packages.sh
```

Build a subset:

```sh
./development/build-all-packages.sh veldmuis-branding veldmuis-release
```

Native package artifacts are written beside their PKGBUILDs under `packages/`.
Generated package artifacts are ignored by Git.

## Build NVIDIA 580xx Packages

The NVIDIA 580xx package bases are defined in:

```text
packages/veldmuis-nvidia-legacy/nvidia-580xx-package-set.sh
```

Build from the vendored recipes under `packages/nvidia-580xx-src` (the normal
release path):

```sh
./development/build-nvidia-packages.sh
```

Build from the upstream AUR repositories only for ad-hoc work. Do not use this
mode for production publication:

```sh
VELDMUIS_NVIDIA_SOURCE=upstream VELDMUIS_NVIDIA_REF_MODE=latest ./development/build-nvidia-packages.sh
```

Resolve the vendored recipe content hashes without building:

```sh
./development/build-nvidia-packages.sh --resolve-only
```

Validate already-built NVIDIA artifacts:

```sh
./development/build-nvidia-packages.sh --validate-only
```

The output directory defaults to:

```text
artifacts/nvidia-packages/current/
```

The NVIDIA manifest records the recipe content hash and pre-build hashes for the
source inputs present in each recipe checkout. These records make the selected
inputs auditable; they do not prove that the upstream source is safe or that the
package can be rebuilt byte-for-byte.

## NVIDIA Recipe Watch

The `NVIDIA Recipe Watch` workflow compares the vendored recipes with the
upstream AUR package repositories. When they differ, it mirrors the changed
recipes into `packages/nvidia-580xx-src/<package_base>/`, updates
`packages/nvidia-580xx-src/upstream-refs.txt`, and opens a pull request on a
`chore/nvidia-recipe-sync` branch for review. The pull request is opened with
the `VELDMUIS_SYNC_TOKEN` repository secret so its checks run without an
approval prompt. The signed package
repository refresh then rebuilds and publishes the vendored recipes after that
pull request is merged.

## muis Release Watch

The `muis Release Watch` workflow resolves the latest signed muis release with
`development/resolve-muis-release.sh`. When the pinned version in
`packages/veldmuis-muis/PKGBUILD` differs, it pins the new version on a
`chore/muis-release-pin` branch and opens a pull request for review. The pull
request is opened with the `VELDMUIS_SYNC_TOKEN` repository secret so its checks
run without an approval prompt. The package refresh rebuilds and publishes
`veldmuis-muis` after that pull request is merged.

## Skemer Release Watch

The `Skemer Release Watch` workflow resolves the latest signed Skemer release
with `development/resolve-skemer-release.sh`. When the pinned version in
`packages/veldmuis-skemer/PKGBUILD` differs, it pins the new version on a
`chore/skemer-release-pin` branch and opens a pull request for review. The pull
request is opened with the `VELDMUIS_SYNC_TOKEN` repository secret so its checks
run without an approval prompt.

`veldmuis-skemer` is part of `veldmuis-common` and the installer base package
set, so every default install includes it. The
`Skemer Release Watch` workflow pins new signed releases on the
`chore/skemer-release-pin` branch.

The Skemer keyring files are copied from the Skemer repository's
`packaging/keys/` into `development/skemer-keyring/`. The watcher skips its run
until those files exist. The Skemer repository's `libalpm ABI Watch` opens an
issue when the pacman soname changes; the package dependency must be updated
with the rebuild.

## Calamares Release Watch

Calamares is not in the Arch repositories, so `packages/calamares/` is a
vendored package with local patches. The `Calamares Release Watch` workflow
compares the pinned `pkgver` with the latest upstream release and opens an issue
when they differ. Review the upstream release and the local patches before
bumping the version.

## Build The Local Package Repository

After native packages and NVIDIA artifacts exist, build signed local repositories:

```sh
./development/build-local-repo.sh
```

This creates:

```text
repos/veldmuis-core/os/x86_64/
repos/veldmuis-extra/os/x86_64/
```

Requirements:

- A usable GnuPG signing key.
- A signing fingerprint marker, by default:

```text
~/.local/share/veldmuis/keyring-private/current-signing-key.fpr
```

The script signs package files and repository databases.

## Build The Offline Installer Repository

The offline image carries a signed repository with every official Arch package
the installer can request, so an installation needs no network.

```sh
VELDMUIS_KEY_FPR_FILE=/home/builder/current-signing-key.fpr \
VELDMUIS_ARCH_SNAPSHOT=2026/12/12 \
  ./development/build-offline-install-repo.sh
```

`VELDMUIS_ARCH_SNAPSHOT` is an Arch Linux Archive date. The script resolves the
union of every installer choice from `installer-package-sets.sh`, downloads the
closure from that frozen snapshot, verifies all Arch and Veldmuis signatures,
keeps the official Arch packages byte-identical with their signatures under
`repos/veldmuis-offline/os/x86_64/`, signs the offline database with the release
key, and writes the package manifest and build record under `repos/manifests/`.

Validate the result before using it:

```sh
./development/check-offline-install-repo.sh
```

The validator resolves every installer selection against the embedded
repositories only, fails if any package would come from a non-local source, and
reports each selection's Arch package footprint.

## Build The ISO

Build the ISO from the current local repositories:

```sh
./development/build-archiso.sh
```

The ISO build requires:

- `mkarchiso`
- root privileges through `sudo`
- a built local `repos/` tree, including `repos/veldmuis-offline/`
- Veldmuis keyring files under `packages/veldmuis-keyring/`

The script uses the local repositories from `repos/` as the package source when
`mkarchiso` builds the live image, then embeds `veldmuis-core`,
`veldmuis-extra`, `veldmuis-offline` and their manifests under
`/opt/veldmuis/repo` and writes the `/etc/veldmuis/offline-install` marker. The
installer resolves every package from that copy, so the image is self-contained.
The build fails if the offline repository is missing, unsigned, or does not
match its recorded manifest.

Local ISO output is written outside the repository, under the workspace-level
build directory:

```text
../build/archiso/out/
```

Release images are named `veldmuis-<tag>-x86_64.iso`; debug builds use the
`-debug` suffix.

### Debug Builds

A debug ISO enables `sshd` in the live session and installs an authorized key
for the `live` user, so a real install can be inspected while it runs:

```sh
VELDMUIS_DEBUG_SSH_PUBKEY=~/.ssh/id_debug.pub ./development/build-archiso.sh
```

The image is named `veldmuis-<tag>-debug-x86_64.iso`, sets its hostname
to `veldmuis-debug`, and carries `/etc/veldmuis/debug-build`. The release
pipeline sets `VELDMUIS_RELEASE_BUILD=1` and the build refuses to combine that
with a debug key.

## CI Container Build

The release and package-refresh workflows use
`development/run-ci-arch-builder.sh` to build inside Arch containers.

Targets:

```sh
./development/run-ci-arch-builder.sh packages
./development/run-ci-arch-builder.sh iso
```

### Build An Image Without Publishing

`.github/workflows/installer-image-build.yml` builds packages, repositories and
an image on the standard runner, then uploads the image as a workflow artifact.
It creates no tag, no release and no channel update. Dispatch it from the
Actions tab with:

- `ref`: branch, tag or commit to build
- `release_tag`: metadata tag, defaults to today in UTC
- `arch_snapshot`: Arch Linux Archive date for the embedded closure, defaults
  to yesterday in UTC
- `debug_ssh_pubkey`: optional; enables `sshd` for the live user and names the
  image `-debug`

Use it to measure an image, test on real hardware, or hand a debug build to
someone else. The artifact expires after seven days.

The outer script requires Docker and release environment variables, including
the signing key material used only by network-disabled signing stages. The
`iso` target additionally requires `VELDMUIS_RELEASE_TAG` and the exact
`VELDMUIS_RELEASE_SHA`, and runs the offline repository stages
(`offline-download`, `offline-sign`) before the image. `VELDMUIS_ARCH_SNAPSHOT`
selects the Arch Linux Archive date for that repository and defaults to
yesterday in UTC; a rebuild should pass the date recorded in the manifest of
the image being reproduced.

The container flow separates stages:

- Native package build stage: no signing key.
- NVIDIA package build stage: no signing key.
- Signing stage: receives signing key, validates NVIDIA artifacts, has no network.
- Offline repository download stage: network, no signing key.
- Offline repository signing stage: signing key, no network, then validates
  every installer selection against the embedded repositories.
- ISO stage: no signing key, repository mounted read-only.
- Release-metadata stage: receives signing key, has no network, and creates the
  signed manifest, checksum, package inventory, SPDX SBOM, build-input record,
  and release-specific NVIDIA-input manifest.

The outer builder pulls its configured base image, resolves the immutable
repository digest, and uses that digest in the generated Dockerfile. Release
metadata records the requested image, resolved base digest, resulting image ID,
Docker version, relevant build-tool versions, release source commit, and exact
NVIDIA recipe content hashes.

Release metadata can be generated inside an appropriately prepared Arch build
environment with:

```sh
./development/generate-release-metadata.sh
```

The object-storage publisher is:

```sh
./development/publish-r2-release.sh
```

The release workflow first runs `prune-release-storage.sh` to remove every
older release prefix while protecting the tag being published. The publisher
then uploads and verifies release-specific objects before promoting the small
channel documents. The signed manifest is updated last and objects under the
current tag are never overwritten.

## Publish The Package Repository

The package repository publisher is:

```sh
./development/publish-r2-package-repo.sh
```

It publishes:

- `veldmuis-core`
- `veldmuis-extra`
- repository metadata and signatures
- `veldmuis-package-repo.manifest.txt`
- `veldmuis-nvidia-packages.manifest.txt` when present

Publishing requires Cloudflare R2-compatible credentials and environment
variables used by the workflow.

Uploads retry transient object-storage failures, such as a multipart part that
disappears before the upload is completed, and fail immediately on
authentication, authorization, or bucket-configuration errors so a real
permission regression is never hidden behind retries. The shared helper
`development/aws-r2-retry.sh` also sets the AWS CLI transfer defaults that make
these uploads less fragile: 64 MB multipart parts and four concurrent requests.
`R2_RETRY_MAX_ATTEMPTS`, `R2_RETRY_BASE_DELAY_SECONDS`,
`R2_RETRY_MAX_DELAY_SECONDS`, and `R2_VERIFY_ATTEMPTS` override the policy. A
failed run can leave incomplete multipart uploads behind; they are invisible to
package managers but still consume storage, so the package bucket should keep a
lifecycle rule that aborts incomplete multipart uploads older than one day.

## Package Refresh Checks

The package-refresh workflow checks whether the published package repository is
current:

```sh
./development/check-package-repo-refresh.sh
```

It compares:

- current source commit versus the published package repository manifest
- vendored recipe content hashes versus the published NVIDIA manifest

The workflow can force a refresh or simulate an NVIDIA build failure to test the
failure path.

A failed NVIDIA build fails the refresh so a stale known-good set is never
published silently. GitHub emails the failure to watchers who have Actions
failure notifications enabled (Settings > Notifications > Actions). The monthly
ISO release pipeline still uses the known-good fallback.

## Package Build Cache

The refresh workflow caches built packages keyed by a content hash of each
package directory (`development/package-build-cache.sh`). On a refresh, packages
whose inputs did not change are restored from the cache instead of being rebuilt;
signing, repository assembly, and publication still stage and sign the full set.

The cache is a GitHub Actions cache scoped to `main`. It does not invalidate when
the builder base image changes, so unchanged packages keep their last built
artifact across toolchain updates. To force a full rebuild, run the workflow with
`rebuild_all` enabled, or bump `VELDMUIS_PACKAGE_BUILD_CACHE_SCHEMA` in
`development/package-build-cache.sh` to invalidate every entry.

## Local VM And USB Helpers

Rebuild changed packages, rebuild the local repo and ISO, then create a fresh
test VM:

```sh
./development/rebuild-iso-vm.sh
```

Create a VM to test installation:

```sh
./development/create-arch-test-vm.sh /path/to/veldmuis.iso
```

Rebuild changed packages, rebuild the local repo and ISO, then write the newest
ISO to a USB disk:

```sh
USB_DEVICE=/dev/sdX ./development/rebuild-iso-usb.sh
```

The USB helper writes to a block device. Confirm the target device before
running it.
