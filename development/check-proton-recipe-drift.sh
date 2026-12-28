#!/usr/bin/env bash

set -euo pipefail

export LC_ALL=C

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="${CI_REPO_ROOT:-$(cd "${script_dir}/.." && pwd)}"
pkgbuild="${VELDMUIS_PROTON_PKGBUILD:-${repo_root}/packages/veldmuis-proton/PKGBUILD}"
setup_script="${VELDMUIS_PROTON_SETUP_SCRIPT:-${repo_root}/packages/veldmuis-proton/veldmuis-proton-setup}"
api_root="${VELDMUIS_PROTON_API_ROOT:-https://api.github.com}"
proton_branch="${VELDMUIS_PROTON_BRANCH:-experimental_11.0}"
report_file=""

# shellcheck source=development/proton-recipe-lib.sh
. "${script_dir}/proton-recipe-lib.sh"

die() {
  printf '[check-proton-recipe-drift] ERROR: %s\n' "$*" >&2
  exit 1
}

log() {
  printf '[check-proton-recipe-drift] %s\n' "$*"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

write_output() {
  [[ -n "${GITHUB_OUTPUT:-}" ]] || return 0
  printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT}"
}

usage() {
  cat <<'EOF'
Usage:
  check-proton-recipe-drift.sh --report PATH

Environment:
  VELDMUIS_PROTON_API_ROOT=https://api.github.com
  VELDMUIS_PROTON_BRANCH=experimental_11.0
  GITHUB_TOKEN=... (optional, raises the GitHub API rate limit)
  VELDMUIS_PROTON_PKGBUILD=/path/to/PKGBUILD
  VELDMUIS_PROTON_SETUP_SCRIPT=/path/to/veldmuis-proton-setup

Writes a Markdown report and sets drift=true|false in GITHUB_OUTPUT.
EOF
}

main() {
  local -A build=()
  local pinned_pkgver pinned_pkgrel pinned_wine_commit expected_base
  local key value wine_short
  local -a reasons=()

  while (($# > 0)); do
    case "$1" in
      --report)
        shift
        (($# > 0)) || die "--report requires a path"
        report_file="$1"
        ;;
      -h|--help)
        usage
        return 0
        ;;
      *)
        usage >&2
        die "Unsupported argument: $1"
        ;;
    esac
    shift
  done

  [[ -n "${report_file}" ]] || die "A report path is required"
  [[ -r "${pkgbuild}" ]] || die "Proton package PKGBUILD not readable: ${pkgbuild}"
  [[ -r "${setup_script}" ]] || die "Proton setup script not readable: ${setup_script}"

  require_cmd curl
  require_cmd python3
  require_cmd sed

  pinned_pkgver="$(bash -c 'source "$1"; printf "%s" "${pkgver:-}"' _ "${pkgbuild}")"
  pinned_pkgrel="$(bash -c 'source "$1"; printf "%s" "${pkgrel:-}"' _ "${pkgbuild}")"
  pinned_wine_commit="$(bash -c 'source "$1"; printf "%s" "${_wine_commit:-}"' _ "${pkgbuild}")"
  expected_base="$(sed -n 's/^readonly expected_base_version="\([^"]*\)"$/\1/p' "${setup_script}")"

  [[ -n "${pinned_pkgver}" && -n "${pinned_pkgrel}" ]] \
    || die "Unable to read pkgver/pkgrel from ${pkgbuild}"
  [[ "${pinned_wine_commit}" =~ ^[0-9a-f]{40}$ ]] \
    || die "Unable to read a 40-character _wine_commit from ${pkgbuild}"
  [[ -n "${expected_base}" ]] \
    || die "Unable to read expected_base_version from ${setup_script}"

  while IFS='=' read -r key value; do
    [[ -n "${key}" ]] || continue
    build["${key}"]="${value}"
  done < <(proton_latest_build "${api_root}" "${proton_branch}")

  for key in proton_commit version date wine_short base_version; do
    [[ -n "${build[${key}]:-}" ]] || die "Upstream Proton build response did not include ${key}"
  done
  wine_short="${build[wine_short]}"

  if [[ "${pinned_wine_commit:0:${#wine_short}}" != "${wine_short}" ]]; then
    reasons+=("Wine commit differs: pinned ${pinned_wine_commit}, upstream build uses ${wine_short}.")
  fi
  if [[ "${expected_base}" != "${build[base_version]}" ]]; then
    reasons+=("Proton Experimental snapshot differs: setup expects ${expected_base}, upstream is ${build[base_version]}.")
  fi
  if [[ "${pinned_pkgver}" != "${build[version]}.${build[date]}" ]]; then
    reasons+=("Package version differs: pinned ${pinned_pkgver}, upstream maps to ${build[version]}.${build[date]}.")
  fi

  {
    printf '# Proton Experimental recipe drift\n\n'
    printf 'Generated at: %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '## Pinned\n\n'
    printf -- '- pkgver: %s-%s\n' "${pinned_pkgver}" "${pinned_pkgrel}"
    printf -- '- Wine commit: %s\n' "${pinned_wine_commit}"
    printf -- '- Setup snapshot: %s\n\n' "${expected_base}"
    printf '## Upstream\n\n'
    printf 'Branch: ValveSoftware/Proton %s\n\n' "${proton_branch}"
    printf -- '- Proton commit: %s\n' "${build[proton_commit]}"
    printf -- '- Build id: %s\n' "${build[build_id]:-unknown}"
    printf -- '- Snapshot: %s\n' "${build[base_version]}"
    printf -- '- Wine commit: %s\n\n' "${wine_short}"
    if ((${#reasons[@]} == 0)); then
      printf 'Result: pinned Proton Experimental recipe is current.\n'
    else
      printf '## Drift\n\n'
      printf -- '- %s\n' "${reasons[@]}"
      printf '\nResult: drift detected.\n'
    fi
  } > "${report_file}"

  if ((${#reasons[@]} == 0)); then
    write_output drift "false"
    log "Pinned Proton Experimental recipe is current (${build[base_version]})."
  else
    write_output drift "true"
    log "Proton Experimental recipe drift detected; report: ${report_file}"
  fi

}

main "$@"
