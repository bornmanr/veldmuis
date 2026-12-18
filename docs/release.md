# Release Process

Veldmuis releases are date-tagged builds from `main`. The rolling package
repository has its own workflow. The installer release workflow publishes the
single offline-capable installer image. Installer artifacts use immutable
versioned paths while published; the small stable channel document selects the
currently promoted build without storing a second copy of the ISO. The channel
name `network` is retained for compatibility with existing download URLs.

## Tag Formats

Supported release tags are:

- Monthly scheduled release: `YYYY.MM`
- First manual release on a UTC date: `YYYY.MM.DD`
- Later manual releases on the same UTC date: `YYYY.MM.DD.N`, starting at `.2`

Examples:

```text
2026.04
2026.04.22
2026.04.22.2
```

No `v` prefix, semantic version, alpha, beta, or preview tag format is
supported.

## Scheduled And Manual Releases

The `Installer Release` workflow is defined in
`.github/workflows/release.yml`. It runs as a monthly schedule or by manual
dispatch with an explicit daily tag. Manual
release dispatch is accepted only from `main`.

Manual release tags must be the next valid tag for that UTC date. For example,
if `2026.04.22` exists, the next release on that date must be
`2026.04.22.2`.

## Immutability Policy

Release tags and release-specific object paths are immutable while published.
Do not move, overwrite, or reuse them. After publishing and verifying a new
installer image and its channel, the workflow removes every older release
prefix while protecting the new tag. Git tags, GitHub releases, and their
authenticated metadata remain the historical record. If a published release is
wrong, fix the source and publish the next valid release tag.

The workflow rejects a release if:

- The tag format is unsupported.
- A same-day manual release sequence is skipped.
- The tag or GitHub release already exists.
- The source no longer matches the `main` commit resolved during validation.
- Signed metadata is absent, invalid, or inconsistent with the build.

The release tag is created only after packages, repositories, the ISO, and its
signed metadata have built successfully. A later external publication failure
can still consume a tag; recovery uses the next valid tag rather than moving or
reusing the failed one.

### Failed Publication

If a build or publication step fails after the release tag is created, do not
move or reuse the tag. Fix the cause, confirm that no GitHub release exists for
the failed tag, and publish the next valid tag. Release-specific paths are never
reused.

## Current Workflow Shape

At a high level, the workflow:

1. Resolves a valid tag and exact `main` commit.
2. Checks out that commit with persisted credentials disabled.
3. Checks repository hygiene and the release environment contract.
4. Builds native packages and the vendored NVIDIA artifacts without signing
   material.
5. Signs packages and repository databases in a network-disabled container.
6. Downloads the offline Arch package closure from one dated Arch Linux Archive
   snapshot, without signing material.
7. Signs the embedded offline repository in a network-disabled container and
   validates every installer selection against it.
8. Builds the ISO without signing material.
9. Generates the package inventory, SPDX SBOM, build-input record, checksum,
   and signed manifest in a network-disabled container.
10. Creates the annotated tag for the exact built commit.
11. Uploads and verifies immutable installer release objects.
12. Promotes the stable channel document and signed channel manifest.
13. Removes legacy mutable ISO aliases after the channel is usable.
14. Creates the GitHub release and attaches the authenticated metadata.
15. Verifies the published channel and release policy.
16. Removes all earlier installer release prefixes while protecting the new tag.

Reusable workflow actions are pinned to complete commit SHAs. Workflow token
permissions are read-only by default and elevated only for the publication job.
Signing material is passed only to network-disabled signing stages, while
object-storage credentials are passed only to publisher steps. Release jobs do
not receive bucket-administration credentials or modify bucket configuration.

## Protected Release Environment

The hosted environment must be named `release` and restricted to `main`.
Required reviewers are not enabled in the current solo-maintainer setup. The
merge to `main` is the publication gate; this is a deliberate trade-off and is
documented in `SECURITY.md`. Its secret inventory is limited to:

```text
VELDMUIS_GPG_PRIVATE_KEY
VELDMUIS_GPG_FPR
CF_R2_ACCESS_KEY_ID
CF_R2_SECRET_ACCESS_KEY
CF_R2_PACKAGE_ACCESS_KEY_ID
CF_R2_PACKAGE_SECRET_ACCESS_KEY
```

The workflow checks that those named secrets and the required non-secret
variables are populated, without retrieving or printing secret values. Review
the hosted environment against this list after any publication-provider or
maintainer-access change.

The two `CF_R2_*` credential pairs use Object Read & Write access scoped to
their respective buckets. Do not grant the release environment administrative
bucket permissions.

### Watcher Credentials

The scheduled `muis Release Watch` and `NVIDIA Recipe Watch` workflows use the
`VELDMUIS_SYNC_TOKEN` repository secret: a fine-grained PAT with Contents and
Pull requests write access. It is long-lived; rotate it on a schedule and keep
it scoped to this repository.

## Cloudflare R2 Bucket Configuration

The website reads the installer channel documents from the download domain,
so the release bucket must allow browser reads from the website origins. CORS
is bucket infrastructure, not part of an individual release. Configure it once
in the Cloudflare dashboard before the first channel publication.

Open R2 Object Storage, select `veldmuis-releases`, open **Settings**, and add
this policy under **CORS Policy** using the JSON editor:

```json
[
  {
    "AllowedOrigins": [
      "https://veldmuislinux.org",
      "https://www.veldmuislinux.org"
    ],
    "AllowedMethods": ["GET", "HEAD"],
    "AllowedHeaders": ["*"],
    "ExposeHeaders": ["Content-Length", "ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

The installer workflows deliberately cannot modify bucket configuration with
their object-scoped publication credentials. If the custom domain already has
cached objects when the policy changes, purge that hostname's cache before
testing browser access.

## Published Artifacts

Each release has an immutable directory:

```text
https://downloads.veldmuislinux.org/iso/releases/TAG/
```

It contains:

```text
veldmuis-TAG-x86_64.iso
veldmuis-TAG-x86_64.iso.sha256
veldmuis-TAG-x86_64.manifest.txt
veldmuis-TAG-x86_64.manifest.txt.sig
veldmuis-TAG-x86_64.packages.tsv
veldmuis-TAG-x86_64.spdx
veldmuis-TAG-x86_64.build-inputs.txt
veldmuis-TAG-x86_64.nvidia-packages.manifest.txt
```

Small channel documents identify the promoted installer release. The channel
name is historical and does not mean the current image needs a network:

```text
https://downloads.veldmuislinux.org/iso/channels/network.json
https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt
https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt.sig
```

Each JSON channel document contains the immutable ISO, checksum, signed
manifest, and detached-signature URLs. The manifest and signature are also
copied to small channel-specific paths for command-line verification. The JSON
document is promoted last and no mutable path contains ISO bytes.

The currently published release retains the checksum, signed manifest and
signature, package inventory, SPDX SBOM, build inputs, and the exact NVIDIA
recipe manifest. Release notes retain authenticated metadata for historical releases,
but their object-storage ISO links expire when the next release prunes the old
prefix. Release-specific paths are never reused. The ISO bytes themselves are
not retained after pruning.

The SPDX file is a package inventory, not a full SBOM: it records package
names, versions, and source repositories, with `NOASSERTION` for licenses and
download locations.

## Manifest And Build Inputs

The signed release manifest records:

```text
release_tag
release_sha
installer
release_path
iso_name
sha256
iso_bytes
checksum_name
package_inventory_name
package_inventory_sha256
sbom_name
sbom_sha256
build_inputs_name
build_inputs_sha256
nvidia_manifest_name
nvidia_manifest_sha256
signing_fingerprint
builder_base_digest
built_at_utc
```

The build-input record adds the requested builder image, immutable base-image
digest, resulting builder image ID, Docker version, repository source commit,
build-tool versions, and NVIDIA recipe content hashes. The TSV and SPDX files
record the installed ISO package names, exact versions, and source repository
classification.

See [Security Policy](../SECURITY.md) for the signature-first verification
flow.

## Package Repository Publication

The release workflow publishes `veldmuis-core` and `veldmuis-extra` to:

```text
https://packages.veldmuislinux.org/
```

The package repository publication writes:

- `index.html`
- `veldmuis-package-repo.manifest.txt`
- Repository databases and signatures.
- Package files and detached package signatures.
- `veldmuis-nvidia-packages.manifest.txt` when NVIDIA artifacts are present.

Veldmuis pacman configurations require both package and repository-database
signatures.

## Release Notes

Maintainer-authored release notes live under `development/release-notes/`, with
one optional file named for the release tag, such as:

```text
development/release-notes/2026.04.22.md
```

When present, the workflow prepends it to generated commit-list output.
Otherwise it generates a minimal release body. See
`development/release-notes/README.md` for the maintainer convention.

## Release Checks

Local source checks:

```sh
./development/check-release-policy.sh
```

Remote release checks require GitHub CLI authentication:

```sh
VELDMUIS_NETWORK_CHANNEL_URL=https://downloads.veldmuislinux.org/iso/channels/network.json \
VELDMUIS_NETWORK_MANIFEST_URL=https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt \
VELDMUIS_NETWORK_MANIFEST_SIGNATURE_URL=https://downloads.veldmuislinux.org/iso/channels/network.manifest.txt.sig \
  ./development/check-release-policy.sh --remote
```
