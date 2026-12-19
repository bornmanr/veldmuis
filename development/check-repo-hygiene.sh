#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"

log() {
  printf '[check-repo-hygiene] %s\n' "$*"
}

die() {
  printf '[check-repo-hygiene] ERROR: %s\n' "$*" >&2
  exit 1
}

tracked_bash_scripts() {
  local file

  git -C "${repo_root}" ls-files -z | while IFS= read -r -d '' file; do
    [[ -f "${repo_root}/${file}" ]] || continue

    case "${file}" in
      *.sh|archiso/veldmuis/airootfs/usr/local/bin/*|packages/veldmuis-boot/veldmuis-kernel-install-sync)
        printf '%s\0' "${file}"
        continue
        ;;
    esac

    if head -n 1 "${repo_root}/${file}" | grep -Eq '^#! */(usr/bin/env +bash|bin/bash)'; then
      printf '%s\0' "${file}"
    fi
  done
}

check_shell_syntax() {
  local -a scripts=()
  local script

  mapfile -d '' -t scripts < <(tracked_bash_scripts)
  ((${#scripts[@]} > 0)) || die "No Bash scripts found to check."

  log "Checking Bash syntax for ${#scripts[@]} tracked scripts"
  for script in "${scripts[@]}"; do
    bash -n "${repo_root}/${script}"
  done

  if command -v shellcheck >/dev/null 2>&1; then
    log "Running shellcheck"
    (
      cd "${repo_root}"
      shellcheck -x "${scripts[@]}"
    )
  else
    log "shellcheck not installed; skipped optional shell lint"
  fi
}

array_entry_count() {
  local file="$1" name="$2"
  awk -v name="${name}" '
    function add_entries(text) {
      gsub(/[^"]/, "", text)
      total += length(text) / 2
    }
    $0 ~ ("^" name "=\\(") {
      rest = $0
      sub(("^" name "=\\("), "", rest)
      if (rest ~ /\)/) {
        sub(/\).*/, "", rest)
        add_entries(rest)
        next
      }
      add_entries(rest)
      inside = 1
      next
    }
    inside && /^\)/ { inside = 0; next }
    inside { add_entries($0) }
    END { print total + 0 }
  ' "${file}"
}

check_pkgbuild_syntax() {
  local -a pkgbuilds=()
  local pkgbuild source_count checksum_count

  mapfile -d '' -t pkgbuilds < <(
    git -C "${repo_root}" ls-files -z | while IFS= read -r -d '' file; do
      case "${file}" in
        packages/*/PKGBUILD)
          printf '%s\0' "${file}"
          ;;
      esac
    done
  )
  ((${#pkgbuilds[@]} > 0)) || die "No package PKGBUILDs found to check."

  log "Checking Bash syntax and checksum counts for ${#pkgbuilds[@]} package PKGBUILDs"
  for pkgbuild in "${pkgbuilds[@]}"; do
    bash -n "${repo_root}/${pkgbuild}"

    if [[ "${pkgbuild}" =~ ^packages/[^/]+/PKGBUILD$ ]]; then
      source_count="$(array_entry_count "${repo_root}/${pkgbuild}" source)"
      checksum_count="$(array_entry_count "${repo_root}/${pkgbuild}" sha256sums)"
      if (( source_count != checksum_count )); then
        die "${pkgbuild} has ${source_count} source entries but ${checksum_count} sha256sums entries."
      fi
    fi
  done
}

check_tracked_artifacts() {
  local -a generated_artifacts=()

  mapfile -t generated_artifacts < <(
    git -C "${repo_root}" ls-files | grep -E \
      '^packages/[^/]+/(pkg|src)/|^artifacts/|^build/|\.pkg\.tar(\.[^.]+)?$|\.pkg\.tar\.[^.]+(\.sig)?$|\.iso$|\.iso\.sha256$' || true
  )

  ((${#generated_artifacts[@]} == 0)) || {
    printf '%s\n' "${generated_artifacts[@]}" >&2
    die "Generated package, ISO, or build artifacts are tracked."
  }

  log "No tracked package, ISO, or build artifacts found"
}

check_tracked_signing_secrets() {
  local -a secret_content_files=()
  local -a secret_path_files=()
  local armor_pattern='BEGIN PGP '

  armor_pattern+='(PRIVATE|SECRET) KEY BLOCK'

  mapfile -t secret_content_files < <(
    git -C "${repo_root}" grep -Il -E \
      "${armor_pattern}" -- 2>/dev/null || true
  )
  mapfile -t secret_path_files < <(
    git -C "${repo_root}" ls-files | grep -E \
      '(^|/)(VELDMUIS_GPG_PRIVATE_KEY\.asc|veldmuis-private-key\.asc|veldmuis-revocation-cert\.rev|ownertrust\.txt|current-signing-key\.fpr|keyring-backup[^/]*\.(gpg|zip))$' || true
  )

  if ((${#secret_content_files[@]} > 0 || ${#secret_path_files[@]} > 0)); then
    printf '%s\n' "${secret_content_files[@]}" "${secret_path_files[@]}" | \
      awk 'NF && !seen[$0]++' >&2
    die "Private signing-key or recovery material is tracked."
  fi

  log "No private signing-key or recovery material is tracked"
}

check_release_policy() {
  log "Checking release and versioning policy"
  "${repo_root}/development/check-release-policy.sh"
}

main() {
  check_shell_syntax
  check_pkgbuild_syntax
  check_tracked_artifacts
  check_tracked_signing_secrets
  check_release_policy
}

main "$@"
