#!/usr/bin/env bash

set -euo pipefail

export LC_ALL=C

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="${CI_REPO_ROOT:-$(cd "${script_dir}/.." && pwd)}"
pkg_dir="${VELDMUIS_PROTON_PACKAGE_DIR:-${repo_root}/packages/veldmuis-proton}"
pkgbuild="${VELDMUIS_PROTON_PKGBUILD:-${pkg_dir}/PKGBUILD}"
setup_script="${VELDMUIS_PROTON_SETUP_SCRIPT:-${pkg_dir}/veldmuis-proton-setup}"
api_root="${VELDMUIS_PROTON_API_ROOT:-https://api.github.com}"
archive_root="${VELDMUIS_PROTON_ARCHIVE_ROOT:-https://github.com/ValveSoftware/wine/archive}"
proton_branch="${VELDMUIS_PROTON_BRANCH:-experimental_11.0}"
skip_patch_check="${VELDMUIS_PROTON_SKIP_PATCH_CHECK:-0}"

# shellcheck source=development/proton-recipe-lib.sh
. "${script_dir}/proton-recipe-lib.sh"

die() {
  printf '[sync-proton-recipe] ERROR: %s\n' "$*" >&2
  exit 1
}

log() {
  printf '[sync-proton-recipe] %s\n' "$*"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

usage() {
  cat <<'EOF'
Usage:
  sync-proton-recipe.sh

Updates packages/veldmuis-proton/PKGBUILD and veldmuis-proton-setup to the
latest ValveSoftware/Proton experimental_11.0 build, verifies the Wine patches
still apply, and refreshes the Wine tarball and setup checksums.

Environment:
  VELDMUIS_PROTON_API_ROOT=https://api.github.com
  VELDMUIS_PROTON_ARCHIVE_ROOT=https://github.com/ValveSoftware/wine/archive
  VELDMUIS_PROTON_BRANCH=experimental_11.0
  GITHUB_TOKEN=... (optional, raises the GitHub API rate limit)
  VELDMUIS_PROTON_SKIP_PATCH_CHECK=1 (for tests without Wine sources)
EOF
}

main() {
  local -A build=()
  local -a patch_files=()
  local key value pinned_pkgver pinned_pkgrel pinned_wine_commit expected_base
  local wine_commit new_pkgver new_pkgrel base_version archive_url archive archive_sha setup_sha
  local work_root

  while (($# > 0)); do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      *)
        usage >&2
        die "Unsupported argument: $1"
        ;;
    esac
  done

  [[ -r "${pkgbuild}" ]] || die "Proton package PKGBUILD not readable: ${pkgbuild}"
  [[ -r "${setup_script}" ]] || die "Proton setup script not readable: ${setup_script}"

  require_cmd curl
  require_cmd python3
  require_cmd sha256sum
  require_cmd tar
  require_cmd sed
  if [[ "${skip_patch_check}" != "1" ]]; then
    require_cmd patch
  fi

  pinned_pkgver="$(bash -c 'source "$1"; printf "%s" "${pkgver:-}"' _ "${pkgbuild}")"
  pinned_pkgrel="$(bash -c 'source "$1"; printf "%s" "${pkgrel:-}"' _ "${pkgbuild}")"
  pinned_wine_commit="$(bash -c 'source "$1"; printf "%s" "${_wine_commit:-}"' _ "${pkgbuild}")"
  expected_base="$(sed -n 's/^readonly expected_base_version="\([^"]*\)"$/\1/p' "${setup_script}")"
  [[ "${pinned_wine_commit}" =~ ^[0-9a-f]{40}$ ]] \
    || die "Unable to read a 40-character _wine_commit from ${pkgbuild}"
  [[ -n "${expected_base}" ]] \
    || die "Unable to read expected_base_version from ${setup_script}"

  while IFS='=' read -r key value; do
    [[ -n "${key}" ]] || continue
    build["${key}"]="${value}"
  done < <(proton_latest_build "${api_root}" "${proton_branch}")

  for key in version date wine_short base_version; do
    [[ -n "${build[${key}]:-}" ]] || die "Upstream Proton build response did not include ${key}"
  done

  wine_commit="$(proton_resolve_wine_commit "${api_root}" "${build[wine_short]}")"
  new_pkgver="${build[version]}.${build[date]}"
  base_version="${build[base_version]}"

  if [[ "${expected_base}" == "${base_version}" \
        && "${pinned_wine_commit}" == "${wine_commit}" \
        && "${pinned_pkgver}" == "${new_pkgver}" ]]
  then
    log "veldmuis-proton already pins ${base_version} (Wine ${wine_commit})."
    return 0
  fi

  if [[ "${new_pkgver}" == "${pinned_pkgver}" ]]; then
    new_pkgrel=$((pinned_pkgrel + 1))
  else
    new_pkgrel=1
  fi

  work_root="$(mktemp -d)"
  trap '[[ -n "${work_root:-}" ]] && rm -rf -- "${work_root}"' EXIT

  archive="${work_root}/wine-${wine_commit}.tar.gz"
  archive_url="${archive_root%/}/${wine_commit}.tar.gz"
  log "Downloading Wine ${wine_commit}"
  curl --fail --silent --show-error --location --retry 3 --retry-delay 2 \
    "${archive_url}" --output "${archive}"
  archive_sha="$(sha256sum "${archive}" | awk '{print $1}')"

  patch_files=(
    "mr8451-ntdll-grow-mapped-file-on-commit.patch"
    "mr8451-map-noreserve.patch"
  )
  if [[ "${skip_patch_check}" != "1" ]]; then
    mkdir -p "${work_root}/source"
    tar -xzf "${archive}" -C "${work_root}/source" \
      "wine-${wine_commit}/dlls/ntdll/unix/virtual.c" \
      "wine-${wine_commit}/server/mapping.c"
    for patch_file in "${patch_files[@]}"; do
      [[ -r "${pkg_dir}/${patch_file}" ]] || die "Missing local patch: ${pkg_dir}/${patch_file}"
      if ! patch --dry-run -Np1 -d "${work_root}/source/wine-${wine_commit}" \
        -i "${pkg_dir}/${patch_file}" >/dev/null 2>"${work_root}/patch.err"
      then
        cat "${work_root}/patch.err" >&2
        die "Patch ${patch_file} no longer applies to Wine ${wine_commit}; rebase patches before syncing."
      fi
    done
    log "Local Wine patches apply cleanly to ${wine_commit}"
  fi

  python3 - "${setup_script}" "${base_version}" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
base_version = sys.argv[2]
text = path.read_text()
updated, count = re.subn(
    r'(?m)^readonly expected_base_version="[^"]*"$',
    f'readonly expected_base_version="{base_version}"',
    text,
)
if count != 1:
    raise SystemExit(f"could not update expected_base_version in {path}")
path.write_text(updated)
PY

  setup_sha="$(sha256sum "${setup_script}" | awk '{print $1}')"

  python3 - "${pkgbuild}" "${new_pkgver}" "${new_pkgrel}" "${wine_commit}" "${archive_sha}" "${setup_sha}" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
pkgver, pkgrel, wine_commit, archive_sha, setup_sha = sys.argv[2:]
lines = path.read_text().splitlines(keepends=True)

def replace_assignment(lines, key, value):
    prefix = key + "="
    for index, line in enumerate(lines):
        if line.startswith(prefix):
            lines[index] = f"{key}={value}\n"
            return
    raise SystemExit(f"missing assignment: {key}")

replace_assignment(lines, "pkgver", pkgver)
replace_assignment(lines, "pkgrel", pkgrel)
replace_assignment(lines, "_wine_commit", wine_commit)

source_entries = []
sha_lines = []
index = 0
while index < len(lines):
    line = lines[index]
    if line.startswith("source=("):
        index += 1
        while index < len(lines) and not lines[index].startswith(")"):
            entry = lines[index].strip().rstrip(",").strip()
            if entry.startswith('"') and entry.endswith('"'):
                entry = entry[1:-1]
            if entry:
                source_entries.append(entry)
            index += 1
    elif line.startswith("sha256sums=("):
        index += 1
        while index < len(lines) and not lines[index].startswith(")"):
            if re.match(r'^\s*"[0-9a-f]{64}",?\s*$', lines[index]):
                sha_lines.append(index)
            index += 1
    index += 1

if len(source_entries) != len(sha_lines):
    raise SystemExit("source and sha256sums entries are out of sync")

updates = {}
for entry_index, entry in enumerate(source_entries):
    if entry.startswith("wine-"):
        updates[entry_index] = archive_sha
    elif entry == "veldmuis-proton-setup":
        updates[entry_index] = setup_sha

for entry_index, digest in updates.items():
    line_index = sha_lines[entry_index]
    lines[line_index] = re.sub(r'"[0-9a-f]{64}"', f'"{digest}"', lines[line_index], count=1)

path.write_text("".join(lines))
PY

  log "Pinned veldmuis-proton to ${base_version} (pkgver ${new_pkgver}-${new_pkgrel}, Wine ${wine_commit})."
}

main "$@"
