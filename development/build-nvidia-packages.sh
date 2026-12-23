#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="${CI_REPO_ROOT:-$(cd "${script_dir}/.." && pwd)}"
source_mode="${VELDMUIS_NVIDIA_SOURCE:-local}"
source_dir="${VELDMUIS_NVIDIA_SOURCE_DIR:-${repo_root}/packages/nvidia-580xx-src}"
work_root="${VELDMUIS_NVIDIA_WORK_ROOT:-${repo_root}/artifacts/nvidia-packages/work}"
package_dir="${VELDMUIS_NVIDIA_PACKAGE_DIR:-${repo_root}/artifacts/nvidia-packages/current}"
manifest_path="${VELDMUIS_NVIDIA_MANIFEST:-${package_dir}/veldmuis-nvidia-packages.manifest.txt}"
ref_mode="${VELDMUIS_NVIDIA_REF_MODE:-locked}"
dependency_installer="${VELDMUIS_NVIDIA_DEPENDENCY_INSTALLER:-}"
nvidia_package_set="${VELDMUIS_NVIDIA_580XX_PACKAGE_SET:-${repo_root}/packages/veldmuis-nvidia-legacy/nvidia-580xx-package-set.sh}"

[[ -r "${nvidia_package_set}" ]] || {
  printf '[build-nvidia-packages] ERROR: NVIDIA package set not readable: %s\n' "${nvidia_package_set}" >&2
  exit 1
}
# shellcheck source=packages/veldmuis-nvidia-legacy/nvidia-580xx-package-set.sh
. "${nvidia_package_set}"

package_bases=("${veldmuis_nvidia_580xx_package_bases[@]}")

declare -A official_build_dependency_roots=()
for dependency in "${veldmuis_nvidia_580xx_official_build_dependency_roots[@]}"; do
  official_build_dependency_roots["${dependency}"]=1
done

declare -A resolved_refs=()
declare -A source_input_hashes=()
declare -a source_input_entries=()

log() {
  printf '[build-nvidia-packages] %s\n' "$*"
}

die() {
  printf '[build-nvidia-packages] ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage:
  build-nvidia-packages.sh
  build-nvidia-packages.sh --resolve-only
  build-nvidia-packages.sh --validate-only

Environment:
  VELDMUIS_NVIDIA_SOURCE=local|upstream
  VELDMUIS_NVIDIA_SOURCE_DIR=/path/to/vendored-recipes
  VELDMUIS_NVIDIA_REF_MODE=latest
  VELDMUIS_NVIDIA_WORK_ROOT=/path/to/work
  VELDMUIS_NVIDIA_PACKAGE_DIR=/path/to/package-output
  VELDMUIS_NVIDIA_MANIFEST=/path/to/manifest.txt
  VELDMUIS_NVIDIA_REF_<PACKAGE_BASE>=commit-or-ref

Examples:
  ./development/build-nvidia-packages.sh
  VELDMUIS_NVIDIA_SOURCE=upstream VELDMUIS_NVIDIA_REF_MODE=latest ./development/build-nvidia-packages.sh
  VELDMUIS_NVIDIA_REF_NVIDIA_580XX_UTILS=master ./development/build-nvidia-packages.sh
EOF
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

upstream_repo_url() {
  local package_base="$1"
  printf 'https://aur.archlinux.org/%s.git' "${package_base}"
}

local_recipe_ref() {
  local package_base="$1"
  local recipe_dir="${source_dir}/${package_base}"

  [[ -d "${recipe_dir}" ]] || die "Vendored NVIDIA recipe not found: ${recipe_dir}"

  (
    cd "${recipe_dir}"
    find . \( -type f -o -type l \) -not -path './.git/*' -print0 \
      | LC_ALL=C sort -z \
      | while IFS= read -r -d '' entry; do
          if [[ -L "${entry}" ]]; then
            printf '%s symlink %s\n' "${entry}" "$(readlink "${entry}")"
          else
            printf '%s %s\n' "${entry}" "$(sha256sum "${entry}" | awk '{print $1}')"
          fi
        done \
      | sha256sum \
      | awk '{print $1}'
  )
}

env_ref_name() {
  local package_base="$1"
  local suffix

  suffix="$(printf '%s' "${package_base}" | tr '[:lower:]-' '[:upper:]_')"
  printf 'VELDMUIS_NVIDIA_REF_%s' "${suffix}"
}

latest_ref() {
  local package_base="$1"
  local ref

  ref="$(git ls-remote "$(upstream_repo_url "${package_base}")" HEAD | awk 'NR == 1 {print $1; exit}')"
  [[ -n "${ref}" ]] || die "Unable to resolve latest upstream ref for ${package_base}"
  printf '%s' "${ref}"
}

resolve_ref() {
  local package_base="$1"
  local ref_env_name ref_env_value

  case "${source_mode}" in
    local)
      local_recipe_ref "${package_base}"
      return
      ;;
    upstream)
      ;;
    *)
      die "VELDMUIS_NVIDIA_SOURCE must be local or upstream, got: ${source_mode}"
      ;;
  esac

  ref_env_name="$(env_ref_name "${package_base}")"
  ref_env_value="${!ref_env_name:-}"

  if [[ -n "${ref_env_value}" ]]; then
    printf '%s' "${ref_env_value}"
    return
  fi

  case "${ref_mode}" in
    locked)
      die "VELDMUIS_NVIDIA_REF_MODE=locked was removed with the the removed lock file; set VELDMUIS_NVIDIA_REF_<PACKAGE_BASE> or use latest"
      ;;
    latest)
      latest_ref "${package_base}"
      ;;
    *)
      die "VELDMUIS_NVIDIA_REF_MODE must be locked or latest, got: ${ref_mode}"
      ;;
  esac
}

resolve_all_refs() {
  local package_base

  for package_base in "${package_bases[@]}"; do
    resolved_refs["${package_base}"]="$(resolve_ref "${package_base}")"
  done
}

print_resolved_refs() {
  local package_base

  for package_base in "${package_bases[@]}"; do
    printf '%s %s\n' "${package_base}" "${resolved_refs[${package_base}]}"
  done
}

prepare_output_dirs() {
  rm -rf "${work_root}" "${package_dir}"
  mkdir -p "${work_root}" "${package_dir}"
}

copy_package_outputs() {
  local package_base="$1"
  local build_dir="$2"
  local -a package_paths=()
  local package_path

  mapfile -t package_paths < <(
    find "${build_dir}" -maxdepth 1 -type f \
      -name '*.pkg.tar.zst' \
      ! -name '*-debug-*.pkg.tar.zst' \
      | sort -V
  )

  ((${#package_paths[@]} > 0)) || die "No package artifacts produced for ${package_base}"

  for package_path in "${package_paths[@]}"; do
    cp -f "${package_path}" "${package_dir}/"
  done
}

latest_built_package() {
  local build_dir="$1"
  local package_name="$2"
  local package_path

  package_path="$(find "${build_dir}" -maxdepth 1 -type f \
    -name "${package_name}-*.pkg.tar.zst" \
    ! -name '*-debug-*.pkg.tar.zst' \
    | sort -V \
    | tail -n 1)"

  [[ -n "${package_path}" ]] || die "Built package not found: ${package_name}"
  printf '%s' "${package_path}"
}

install_built_dependencies() {
  local package_base="$1"
  local build_dir="$2"
  local checksum_file
  local package_path

  case "${package_base}" in
    nvidia-580xx-utils)
      package_path="$(latest_built_package "${build_dir}" "nvidia-580xx-utils")"
      checksum_file="${build_dir}/.veldmuis-nvidia-utils.sha256"
      sha256sum "${package_path}" | awk '{ print $1 }' > "${checksum_file}"
      chmod 644 "${checksum_file}"
      log "Recorded build-dependency checksum: $(cat "${checksum_file}")"
      log "Installing build dependency from local artifact: $(basename "${package_path}")"
      if [[ -n "${dependency_installer}" ]]; then
        sudo "${dependency_installer}"
      else
        sudo pacman -U --noconfirm --needed "${package_path}"
      fi
      ;;
  esac
}

dependency_package_name() {
  local dependency="$1"

  printf '%s' "${dependency%%[<>=]*}"
}

check_isolated_build_dependencies() {
  local package_base="$1"
  local srcinfo dependency dependency_name
  local -A dependency_specs=()
  local -A missing_dependencies=()

  srcinfo="$(makepkg --printsrcinfo)" || \
    die "Unable to inspect SRCINFO for ${package_base}"

  while IFS= read -r dependency; do
    [[ -n "${dependency}" ]] || continue
    dependency_name="$(dependency_package_name "${dependency}")"

    if [[ -n "${official_build_dependency_roots[${dependency_name}]:-}" ]]; then
      dependency_specs["${dependency}"]=1
    elif [[ -n "${resolved_refs[${dependency_name}]:-}" || "${dependency_name}" == "${package_base}" ]]; then
      :
    else
      die "Unapproved NVIDIA build dependency for ${package_base}: ${dependency}"
    fi
  done < <(
    printf '%s\n' "${srcinfo}" | awk '
      $1 == "pkgbase" && $2 == "=" {
        in_pkgbase = 1
        next
      }
      $1 == "pkgname" && $2 == "=" {
        in_pkgbase = 0
        next
      }
      in_pkgbase && ($1 == "depends" || $1 == "makedepends" || $1 == "checkdepends") && $2 == "=" {
        print $3
      }
    '
  )

  for dependency in "${!dependency_specs[@]}"; do
    if ! pacman -T "${dependency}" >/dev/null 2>&1; then
      dependency_name="$(dependency_package_name "${dependency}")"
      missing_dependencies["${dependency_name}"]=1
    fi
  done

  if ((${#missing_dependencies[@]} > 0)); then
    die "Missing isolated NVIDIA build dependencies for ${package_base}: ${!missing_dependencies[*]}"
  fi
}

record_source_inputs() {
  local package_base="$1"
  local build_dir="$2"
  local source_path source_name source_hash
  local found=0

  while IFS= read -r -d '' source_path; do
    source_name="${source_path##*/}"
    case "${source_name}" in
      *.pkg.tar.*|*.log|*.sig)
        continue
        ;;
    esac

    source_hash="$(sha256sum "${source_path}" | awk '{print $1}')"
    source_input_entries+=("${package_base}"$'\t'"${source_name}")
    source_input_hashes["${package_base}:${source_name}"]="${source_hash}"
    found=1
  done < <(find "${build_dir}" -maxdepth 1 -type f -print0 | sort -z)

  ((found == 1)) || die "No source inputs found for ${package_base}"
}

package_info_value() {
  local package_path="$1"
  local key="$2"

  bsdtar -xOf "${package_path}" .PKGINFO \
    | awk -F ' = ' -v key="${key}" '$1 == key {print $2; exit}'
}

package_info_has_value() {
  local package_path="$1"
  local key="$2"
  local expected="$3"

  bsdtar -xOf "${package_path}" .PKGINFO \
    | awk -F ' = ' -v key="${key}" -v expected="${expected}" '
      $1 == key && $2 == expected {
        found = 1
        exit
      }
      END {
        exit !found
      }
    '
}

package_has_license_file() {
  local package_path="$1"
  local package_name="$2"

  bsdtar -tf "${package_path}" \
    | awk -v root="usr/share/licenses/${package_name}" '
      $0 == root || index($0, root "/") == 1 {
        found = 1
        exit
      }
      END {
        exit !found
      }
    '
}

expected_license() {
  local package_name="$1"
  local expected="${veldmuis_nvidia_580xx_expected_licenses[${package_name}]:-}"

  [[ -n "${expected}" ]] || die "Unexpected NVIDIA package artifact: ${package_name}"
  printf '%s' "${expected}"
}

validate_package_artifact() {
  local package_path="$1"
  local package_name expected

  package_name="$(package_info_value "${package_path}" "pkgname")"
  [[ -n "${package_name}" ]] || die "Unable to read package name from: ${package_path}"

  expected="$(expected_license "${package_name}")"
  package_info_has_value "${package_path}" "license" "${expected}" \
    || die "Package ${package_name} does not declare expected license: ${expected}"

  package_has_license_file "${package_path}" "${package_name}" \
    || die "Package ${package_name} does not include a license file under /usr/share/licenses/${package_name}/"
}

validate_package_artifacts() {
  local package_path

  while IFS= read -r package_path; do
    validate_package_artifact "${package_path}"
  done < <(
    find "${package_dir}" -maxdepth 1 -type f \
      -name '*.pkg.tar.zst' \
      | sort -V
  )
}

replace_build_text() {
  local file="$1"
  local old="$2"
  local new="$3"
  local content

  content="$(<"${file}")"
  [[ "${content}" == *"${old}"* ]] || \
    die "Expected license override text not found in ${file}"
  content="${content/"${old}"/"${new}"}"
  printf '%s\n' "${content}" > "${file}"
}

# shellcheck disable=SC2016
apply_local_license_overrides() {
  local package_base="$1"
  local build_dir="$2"
  local pkgbuild="${build_dir}/PKGBUILD"

  case "${package_base}" in
    nvidia-580xx-utils)
      replace_build_text "${pkgbuild}" \
        '    ln -s nvidia-utils "${pkgdir}/usr/share/licenses/opencl-nvidia"' \
        '    ln -s nvidia-580xx-utils "${pkgdir}/usr/share/licenses/${pkgname}"'
      replace_build_text "${pkgbuild}" \
        '    install -Dm644 LICENSE "${pkgdir}/usr/share/licenses/nvidia-utils/LICENSE"' \
        '    install -Dm644 LICENSE "${pkgdir}/usr/share/licenses/${pkgname}/LICENSE"'
      ;;
    lib32-nvidia-580xx-utils)
      replace_build_text "${pkgbuild}" \
        '    ln -s lib32-nvidia-580xx-utils "${pkgdir}/usr/share/licenses/lib32-opencl-nvidia"' \
        '    ln -s lib32-nvidia-580xx-utils "${pkgdir}/usr/share/licenses/${pkgname}"'
      replace_build_text "${pkgbuild}" \
        $'    rm -rf "${pkgdir}"/usr/{include,share,bin}\n    mkdir -p "${pkgdir}/usr/share/licenses"\n    ln -s lib32-nvidia-580xx-utils "${pkgdir}/usr/share/licenses/${pkgname}"' \
        $'    rm -rf "${pkgdir}"/usr/{include,share,bin}\n    install -Dm644 "${srcdir}/${_pkg}/LICENSE" "${pkgdir}/usr/share/licenses/${pkgname}/LICENSE"'
      ;;
    nvidia-580xx-settings)
      replace_build_text "${pkgbuild}" \
        $'  cd "nvidia-settings-${pkgver}"\n  DESTDIR="${pkgdir}" make install' \
        $'  cd "nvidia-settings-${pkgver}"\n  DESTDIR="${pkgdir}" make install\n  install -Dm644 COPYING "${pkgdir}/usr/share/licenses/${pkgname}/COPYING"'
      replace_build_text "${pkgbuild}" \
        $'  cd "nvidia-settings-${pkgver}"\n  install -Dm 644 doc/{NV-CONTROL-API.txt,FRAMELOCK.txt} -t "${pkgdir}/usr/share/doc/${pkgname}"' \
        $'  cd "nvidia-settings-${pkgver}"\n  install -Dm644 COPYING "${pkgdir}/usr/share/licenses/${pkgname}/COPYING"\n  install -Dm 644 doc/{NV-CONTROL-API.txt,FRAMELOCK.txt} -t "${pkgdir}/usr/share/doc/${pkgname}"'
      ;;
  esac
}

validate_expected_package_set() {
  local package_path package_name expected_name
  local -A seen=()

  while IFS= read -r package_path; do
    package_name="$(package_info_value "${package_path}" "pkgname")"
    [[ -n "${package_name}" ]] || die "Unable to read package name from: ${package_path}"
    [[ -z "${seen[${package_name}]:-}" ]] || die "Duplicate NVIDIA package artifact: ${package_name}"
    seen["${package_name}"]=1
  done < <(
    find "${package_dir}" -maxdepth 1 -type f \
      -name '*.pkg.tar.zst' \
      | sort -V
  )

  for expected_name in "${veldmuis_nvidia_580xx_repository_packages[@]}"; do
    [[ -n "${seen[${expected_name}]:-}" ]] || \
      die "Expected NVIDIA package artifact is missing: ${expected_name}"
  done

  ((${#seen[@]} == ${#veldmuis_nvidia_580xx_repository_packages[@]})) || \
    die "NVIDIA package artifact set contains an unexpected number of packages."
}

build_package_base() {
  local package_base="$1"
  local ref="$2"
  local build_dir="${work_root}/${package_base}"

  if [[ "${source_mode}" == "local" ]]; then
    log "Copying vendored ${package_base} recipe from ${source_dir}/${package_base}"
    mkdir -p "${build_dir}"
    cp -a "${source_dir}/${package_base}/." "${build_dir}/"
  else
    log "Cloning ${package_base} at ${ref}"
    git clone --quiet "$(upstream_repo_url "${package_base}")" "${build_dir}"
    git -C "${build_dir}" checkout --quiet --detach "${ref}"
  fi

  apply_local_license_overrides "${package_base}" "${build_dir}"

  log "Building ${package_base}"
  (
    cd "${build_dir}"
    SRCDEST="${build_dir}" makepkg --verifysource --noconfirm
  )
  record_source_inputs "${package_base}" "${build_dir}"
  (
    cd "${build_dir}"
    if [[ -n "${dependency_installer}" ]]; then
      check_isolated_build_dependencies "${package_base}"
      SRCDEST="${build_dir}" makepkg --nodeps --noconfirm --cleanbuild --force
    else
      SRCDEST="${build_dir}" makepkg --syncdeps --noconfirm --cleanbuild --force
    fi
  )

  copy_package_outputs "${package_base}" "${build_dir}"
  install_built_dependencies "${package_base}" "${build_dir}"
}

write_manifest() {
  local manifest_tmp="${manifest_path}.tmp"
  local package_base package_path source_entry source_name source_hash source_package_base

  {
    printf 'built_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'source=%s\n' "${source_mode}"
    printf 'fallback_used=false\n'
    printf 'ref_mode=%s\n' "${ref_mode}"
    printf 'package_dir=%s\n' "${package_dir}"
    printf '\n[package_bases]\n'
    for package_base in "${package_bases[@]}"; do
      if [[ "${source_mode}" == "local" ]]; then
        printf '%s\t%s\t%s\n' \
          "${package_base}" \
          "${resolved_refs[${package_base}]}" \
          "${source_dir}/${package_base}"
      else
        printf '%s\t%s\t%s\n' \
          "${package_base}" \
          "${resolved_refs[${package_base}]}" \
          "$(upstream_repo_url "${package_base}")"
      fi
    done

    printf '\n[source_inputs]\n'
    for source_entry in "${source_input_entries[@]}"; do
      IFS=$'\t' read -r source_package_base source_name <<< "${source_entry}"
      source_hash="${source_input_hashes[${source_package_base}:${source_name}]:-}"
      [[ -n "${source_hash}" ]] || die "Source input hash is missing for ${source_package_base}/${source_name}"
      printf '%s\t%s\t%s\n' \
        "${source_package_base}" "${source_name}" "${source_hash}"
    done

    printf '\n[package_files]\n'
    while IFS= read -r package_path; do
      sha256sum "${package_path}" | awk -v file_name="${package_path##*/}" '{print $1 "\t" file_name}'
    done < <(
      find "${package_dir}" -maxdepth 1 -type f \
        -name '*.pkg.tar.zst' \
        | sort -V
    )
  } > "${manifest_tmp}"

  mv -f "${manifest_tmp}" "${manifest_path}"
}

main() {
  local resolve_only=0
  local validate_only=0
  local package_base

  case "${1:-}" in
    -h|--help)
      usage
      exit 0
      ;;
    --resolve-only)
      resolve_only=1
      ;;
    --validate-only)
      validate_only=1
      ;;
    "")
      ;;
    *)
      usage >&2
      die "Unsupported argument: $1"
      ;;
  esac

  require_cmd awk
  require_cmd tr

  if ((validate_only)); then
    require_cmd bsdtar
    require_cmd find
    require_cmd sort
    [[ -d "${package_dir}" ]] || die "NVIDIA package artifact directory not found: ${package_dir}"
    validate_package_artifacts
    validate_expected_package_set
    log "Validated NVIDIA package artifact set under: ${package_dir}"
    exit 0
  fi

  require_cmd git
  resolve_all_refs

  if (( resolve_only )); then
    print_resolved_refs
    exit 0
  fi

  require_cmd cp
  require_cmd bsdtar
  require_cmd date
  require_cmd find
  require_cmd makepkg
  if [[ -n "${dependency_installer}" ]]; then
    require_cmd pacman
  fi
  require_cmd sha256sum
  require_cmd sort
  require_cmd sudo
  require_cmd tail

  prepare_output_dirs

  for package_base in "${package_bases[@]}"; do
    build_package_base "${package_base}" "${resolved_refs[${package_base}]}"
  done

  validate_package_artifacts
  validate_expected_package_set
  write_manifest
  log "Built NVIDIA package artifacts under: ${package_dir}"
  log "Wrote manifest: ${manifest_path}"
}

main "$@"
