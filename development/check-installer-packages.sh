#!/usr/bin/env bash

# The installer is baked into a released ISO, but every package name it asks for
# is resolved against the live repositories at install time. When a repository
# stops serving a name that a released ISO still requests, the install dies -
# usually after the whole base system has already been downloaded. That is what
# happened when the veldmuis-downloads and veldmuis-gaming metapackages were
# removed a few hours after the 2026.12.05 image was built: every ISO from
# 2026.12.05 or earlier failed with "target not found: veldmuis-downloads" as
# soon as the optional downloads row was selected.
#
# This check closes the gap in both directions:
#
#   current  Every Veldmuis package name the installer in this checkout can
#            request must be built by this repository. With --arch-repos the
#            plain Arch package names are validated against the Arch mirrors
#            too.
#   current image
#            The most recent release tag must still resolve, because that is the
#            image people download. Older images are expected to break as the
#            repository moves; the remedy is to rebuild, not to keep every name
#            alive forever. A deliberate break of the current image is recorded
#            in development/installer-package-retirements.txt and reported.
#
# Use --db-dir with a staged repository root (the layout build-local-repo.sh
# produces) to validate exactly what is about to be published.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"

package_sets_path="packages/veldmuis-calamares-config/installer-package-sets.sh"
users_conf_path="packages/veldmuis-calamares-config/modules/users.conf"
manifest_path="development/package-manifest.sh"
retirements_path="development/installer-package-retirements.txt"

core_repo="veldmuis-core"
extra_repo="veldmuis-extra"
arch="${VELDMUIS_ARCH:-x86_64}"
public_base="${VELDMUIS_PACKAGE_BASE:-https://packages.veldmuislinux.org}"
arch_base="${VELDMUIS_ARCH_MIRROR_BASE:-https://geo.mirror.pkgbuild.com}"

# A released image is supported while people can still install it. The window
# covers the current and the previous monthly release; older images are
# best-effort. Keep this aligned with CONTRIBUTING.md.
protected_releases=1
db_dir=""
use_manifest=0
use_arch_repos=0
retirements_file="${repo_root}/${retirements_path}"
current_ref="WORKTREE"
allowed_shells=("/bin/bash" "/bin/sh" "/usr/bin/bash")

tmp_dir=""

log() {
  printf '[check-installer-packages] %s\n' "$*"
}

die() {
  printf '[check-installer-packages] ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage:
  check-installer-packages.sh [options]

Options:
  --db-dir DIR         Read repository databases from a staged repository root
                       (<DIR>/<repo>/os/<arch>/<repo>.db.tar.gz) instead of the
                       published repositories.
  --manifest           Resolve Veldmuis package names from
                       development/package-manifest.sh instead of a database.
                       Use this for pull request checks, where the packages have
                       not been built and published yet.
  --arch-repos         Also validate plain Arch package names against the Arch
                       mirrors. Requires network access.
  --released N         Protect the N most recent release tags (default 1).
                       The current image must keep installing; older images are
                       superseded by rebuilding, not by keeping names alive.
                       Use 0 to check only the working tree.
  --retirements PATH   File listing package names that were retired on purpose
                       (default development/installer-package-retirements.txt).
                       Point it at an empty file to see the raw failures.
  --ref REF            Check a specific ref instead of the working tree.
  -h, --help           Show this help.

Exit status is 1 when a required installer package name cannot be resolved.
EOF
}

cleanup() {
  [[ -n "${tmp_dir}" ]] && rm -rf "${tmp_dir}"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

repository_db_names() {
  local repository="$1"
  local staged=""
  local candidate=""

  if [[ -n "${db_dir}" ]]; then
    for candidate in \
      "${db_dir}/${repository}/os/${arch}/${repository}.db.tar.gz" \
      "${db_dir}/${repository}/os/${arch}/${repository}.db.tar.zst" \
      "${db_dir}/${repository}/os/${arch}/${repository}.db"; do
      if [[ -f "${candidate}" ]]; then
        staged="${candidate}"
        break
      fi
    done
    [[ -n "${staged}" ]] || die "Repository database not found for ${repository} under ${db_dir}"
    # GNU tar detects the compression of a repository database on its own.
    tar -xOf "${staged}" 2>/dev/null
  else
    curl -fsSL --retry 3 --retry-delay 2 \
      "${public_base}/${repository}/os/${arch}/${repository}.db.tar.gz" \
      | tar -xzO 2>/dev/null
  fi | awk '/^%NAME%$/ { want = 1; next } want { print; want = 0 }'
}

arch_db_names() {
  local repository="$1"

  curl -fsSL --retry 3 --retry-delay 2 \
    "${arch_base}/${repository}/os/${arch}/${repository}.db" \
    | tar -xzO 2>/dev/null \
    | awk '/^%NAME%$/ { want = 1; next } want { print; want = 0 }'
}

read_ref_file() {
  local ref="$1"
  local path="$2"

  if [[ "${ref}" == "WORKTREE" ]]; then
    cat -- "${repo_root}/${path}"
  else
    git -C "${repo_root}" show "${ref}:${path}"
  fi
}

# Prints every package name the installer in the given ref can request.
installer_package_names() {
  local ref="$1"
  local sets_file="${tmp_dir}/installer-package-sets.sh"

  read_ref_file "${ref}" "${package_sets_path}" >"${sets_file}" \
    || die "Cannot read ${package_sets_path} from ${ref}"

  bash -c '
    set +u
    # shellcheck disable=SC1090
    . "$1" >/dev/null 2>&1
    for variable in $(compgen -A variable veldmuis_installer_); do
      [[ "${variable}" == *_packages ]] || continue
      declare -n values="${variable}"
      for value in "${values[@]:-}"; do
        [[ -n "${value}" ]] && printf "%s\n" "${value}"
      done
      unset -n values
    done
  ' _ "${sets_file}" | awk 'NF && !seen[$0]++'
}

manifest_package_names() {
  (
    # shellcheck disable=SC1090,SC1091
    . "${repo_root}/${manifest_path}"
    # shellcheck disable=SC2154
    printf '%s\n' "${veldmuis_package_order[@]}"
  )
}

configured_login_shell() {
  local ref="$1"

  read_ref_file "${ref}" "${users_conf_path}" 2>/dev/null \
    | awk -F': *' '/^[[:space:]]*shell:/ { gsub(/"/, "", $2); print $2; exit }'
}

# All release tags, newest first.
released_tags() {
  git -C "${repo_root}" for-each-ref \
    --sort=-creatordate \
    --format='%(refname:short)' \
    refs/tags
}

# Veldmuis-owned names are the ones this repository has to keep serving. Plain
# Arch names come from upstream and are only checked when asked for.
is_veldmuis_package() {
  [[ "$1" == veldmuis-* || "$1" == *-580xx || "$1" == *-580xx-* ]]
}

main() {
  while (($# > 0)); do
    case "$1" in
      --db-dir)
        shift
        (($# > 0)) || die "--db-dir requires a directory."
        db_dir="$1"
        [[ -d "${db_dir}" ]] || die "Repository root does not exist: ${db_dir}"
        ;;
      --manifest)
        use_manifest=1
        ;;
      --arch-repos)
        use_arch_repos=1
        ;;
      --released)
        shift
        (($# > 0)) || die "--released requires a number."
        [[ "$1" =~ ^[0-9]+$ ]] || die "--released requires a number."
        protected_releases="$1"
        ;;
      --retirements)
        shift
        (($# > 0)) || die "--retirements requires a path."
        retirements_file="$1"
        ;;
      --ref)
        shift
        (($# > 0)) || die "--ref requires a ref."
        current_ref="$1"
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        usage >&2
        die "Unsupported argument: $1"
        ;;
    esac
    shift
  done

  require_cmd git
  require_cmd awk
  require_cmd tar

  tmp_dir="$(mktemp -d -t veldmuis-installer-packages.XXXXXX)"
  trap cleanup EXIT

  declare -A veldmuis_names=()
  declare -A arch_names=()
  declare -A retired=()
  local name=""

  if [[ -f "${retirements_file}" ]]; then
    while read -r name _; do
      [[ -z "${name}" || "${name}" == \#* ]] && continue
      retired["${name}"]=1
    done <"${retirements_file}"
  elif [[ "${retirements_file}" != "${repo_root}/${retirements_path}" ]]; then
    die "Retirement file does not exist: ${retirements_file}"
  fi

  if ((use_manifest)); then
    while IFS= read -r name; do
      [[ -n "${name}" ]] && veldmuis_names["${name}"]=1
    done < <(manifest_package_names)
  else
    while IFS= read -r name; do
      [[ -n "${name}" ]] && veldmuis_names["${name}"]=1
    done < <(repository_db_names "${core_repo}"; repository_db_names "${extra_repo}")
  fi

  if ((use_arch_repos)); then
    while IFS= read -r name; do
      [[ -n "${name}" ]] && arch_names["${name}"]=1
    done < <(arch_db_names core; arch_db_names extra; arch_db_names multilib)
  fi

  local failed=0
  local unchecked=0
  local -a missing=()

  # Names the installer asks for but cannot get, considering only names this
  # repository is responsible for (and Arch names when --arch-repos is set).
  collect_missing() {
    local source_label="$1"
    shift
    local candidate=""

    missing=()
    for candidate in "$@"; do
      if is_veldmuis_package "${candidate}"; then
        [[ -n "${veldmuis_names[${candidate}]:-}" ]] || missing+=("${candidate}")
      elif ((use_arch_repos)); then
        [[ -n "${arch_names[${candidate}]:-}" ]] || missing+=("${candidate}")
      else
        unchecked=$((unchecked + 1))
      fi
    done
    ((${#missing[@]} == 0)) && return 0

    failed=1
    log "FAIL ${source_label}: cannot be installed from the current repositories: ${missing[*]}"
  }

  mapfile -t current_names < <(installer_package_names "${current_ref}")
  collect_missing "${current_ref}" "${current_names[@]}"
  if ((failed == 0)); then
    log "OK   ${current_ref}: all ${#current_names[@]} installer package names resolve"
  fi

  # The current image has to keep installing: it is the one people are told to
  # download. Older images are expected to break as the repository moves, and
  # the remedy is to rebuild, not to keep retired names alive. Names in the
  # retirement file are accepted breaks, so a deliberate cleanup can land before
  # the next image exists.
  local tag=""
  local -a tag_names=()
  local tag_failures=0
  local -a accepted=()
  local -a all_tags=()
  local -a protected_tags=()
  local -a stale_tags=()
  local image_label="the current image"
  if ((protected_releases > 1)); then
    image_label="a protected image"
  fi

  mapfile -t all_tags < <(released_tags)
  if ((${#all_tags[@]} > 0 && protected_releases > 0)); then
    protected_tags=("${all_tags[@]:0:protected_releases}")
  fi

  for tag in "${all_tags[@]}"; do
    [[ -n "${tag}" ]] || continue
    mapfile -t tag_names < <(installer_package_names "${tag}" 2>/dev/null || true)
    ((${#tag_names[@]} > 0)) || continue

    missing=()
    for name in "${tag_names[@]}"; do
      is_veldmuis_package "${name}" || continue
      [[ -n "${veldmuis_names[${name}]:-}" ]] || missing+=("${name}")
    done
    ((${#missing[@]} > 0)) || continue

    local protected=0
    local protected_tag=""
    for protected_tag in "${protected_tags[@]}"; do
      [[ "${protected_tag}" == "${tag}" ]] && protected=1
    done

    if ((protected)); then
      local -a remaining=()
      for name in "${missing[@]}"; do
        if [[ -n "${retired[${name}]:-}" ]]; then
          accepted+=("${name}")
        else
          remaining+=("${name}")
        fi
      done
      ((${#remaining[@]} > 0)) || continue

      tag_failures=$((tag_failures + 1))
      failed=1
      log "FAIL ${tag}: ${image_label} needs packages this repository no longer serves: ${remaining[*]}"
    else
      stale_tags+=("${tag}")
    fi
  done

  if ((${#accepted[@]} > 0)); then
    local -a accepted_names=()
    mapfile -t accepted_names < <(printf '%s\n' "${accepted[@]}" | awk 'NF && !seen[$0]++')
    log "NOTE retired names accepted for the current image: ${accepted_names[*]}"
    log "     that image loses the row; rebuild it instead of keeping the name alive"
  fi

  if ((tag_failures > 0)); then
    log "     ${image_label} must keep installing: rebuild it with this change, or record the"
    log "     break in ${retirements_path}"
  elif ((${#protected_tags[@]} > 0)); then
    if ((${#accepted[@]} > 0)); then
      log "OK   ${#protected_tags[@]} protected image(s) resolve, apart from the retired names above"
    else
      log "OK   ${#protected_tags[@]} protected image(s) still resolve"
    fi
  fi

  if ((${#stale_tags[@]} > 0)); then
    log "NOTE ${#stale_tags[@]} older image(s) no longer resolve, which is expected once superseded"
  fi

  # The login shell is baked into the image the same way package names are. A
  # shell from a package that can be dropped leaves the new user unable to log
  # in, which is how /usr/bin/fish shipped on 2026.12.05.
  local shell=""
  shell="$(configured_login_shell "${current_ref}" || true)"
  if [[ -z "${shell}" ]]; then
    log "WARN ${current_ref}: no login shell configured in ${users_conf_path}"
  else
    local shell_ok=0
    local allowed=""
    for allowed in "${allowed_shells[@]}"; do
      [[ "${shell}" == "${allowed}" ]] && shell_ok=1
    done
    if ((shell_ok)); then
      log "OK   ${current_ref}: login shell ${shell} is part of the base system"
    else
      failed=1
      log "FAIL ${current_ref}: login shell ${shell} is not guaranteed to exist in the installed system"
      log "     use /bin/bash, /bin/sh or /usr/bin/bash unless a check proves the shell is installed"
    fi
  fi

  if ((unchecked > 0)); then
    log "NOTE ${unchecked} plain Arch package names were not validated; pass --arch-repos to check them"
  fi

  ((failed == 0)) || exit 1
  log "All installer package checks passed"
}

main "$@"
