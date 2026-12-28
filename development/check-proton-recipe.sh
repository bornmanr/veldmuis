#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
temp_root="$(mktemp -d -t veldmuis-proton-recipe-check.XXXXXX)"

cleanup() {
  [[ -n "${temp_root}" && "${temp_root}" == /tmp/veldmuis-proton-recipe-check.* ]] || return 0
  rm -rf -- "${temp_root}"
}
trap cleanup EXIT

log() {
  printf '[check-proton-recipe] %s\n' "$*"
}

fail() {
  printf '[check-proton-recipe] ERROR: %s\n' "$*" >&2
  exit 1
}

package_dir="${temp_root}/package"
api_root="file://${temp_root}/api"
archive_dir="${temp_root}/archive"
archive_root="file://${archive_dir}"
mkdir -p "${package_dir}" "${temp_root}/api/repos/ValveSoftware/Proton/commits" \
  "${temp_root}/api/repos/ValveSoftware/wine/commits" "${archive_dir}"

cp "${repo_root}/packages/veldmuis-proton/PKGBUILD" \
  "${repo_root}/packages/veldmuis-proton/veldmuis-proton-setup" \
  "${repo_root}/packages/veldmuis-proton/mr8451-ntdll-grow-mapped-file-on-commit.patch" \
  "${repo_root}/packages/veldmuis-proton/mr8451-map-noreserve.patch" \
  "${repo_root}/packages/veldmuis-proton/00-veldmuis-proton-setup.desktop" \
  "${package_dir}/"

pkgbuild="${package_dir}/PKGBUILD"
setup_script="${package_dir}/veldmuis-proton-setup"

pinned_pkgver="$(bash -c 'source "$1"; printf "%s" "${pkgver}"' _ "${pkgbuild}")"
pinned_wine_commit="$(bash -c 'source "$1"; printf "%s" "${_wine_commit}"' _ "${pkgbuild}")"
pinned_version="${pinned_pkgver%.*}"
pinned_date="${pinned_pkgver##*.}"

write_proton_commit() {
  local version="$1" date="$2" wine_short="$3" sha="$4"
  cat > "${temp_root}/api/repos/ValveSoftware/Proton/commits/experimental_11.0" <<EOF
{"sha":"${sha}","commit":{"message":"experimental-bleeding-edge-${version}-499461-${date}-p2e6721-w${wine_short}-d104cf5-vf5210c"}}
EOF
}

write_wine_commit() {
  local short_ref="$1" sha="$2"
  printf '{"sha":"%s"}\n' "${sha}" \
    > "${temp_root}/api/repos/ValveSoftware/wine/commits/${short_ref}"
}

run_drift_check() {
  local report="$1" output="$2"

  : > "${output}"
  GITHUB_OUTPUT="${output}" \
  VELDMUIS_PROTON_API_ROOT="${api_root}" \
  VELDMUIS_PROTON_PKGBUILD="${pkgbuild}" \
  VELDMUIS_PROTON_SETUP_SCRIPT="${setup_script}" \
    "${repo_root}/development/check-proton-recipe-drift.sh" --report "${report}"
}

run_sync() {
  VELDMUIS_PROTON_API_ROOT="${api_root}" \
  VELDMUIS_PROTON_ARCHIVE_ROOT="${archive_root}" \
  VELDMUIS_PROTON_PACKAGE_DIR="${package_dir}" \
  VELDMUIS_PROTON_PKGBUILD="${pkgbuild}" \
  VELDMUIS_PROTON_SETUP_SCRIPT="${setup_script}" \
  VELDMUIS_PROTON_SKIP_PATCH_CHECK=1 \
    "${repo_root}/development/sync-proton-recipe.sh"
}

test_current_reports_no_drift_and_sync_is_noop() {
  local short_ref="${pinned_wine_commit:0:7}"
  local report="${temp_root}/report-current.md"
  local output="${temp_root}/output-current"
  local before_pkgbuild before_setup

  write_proton_commit "${pinned_version}" "${pinned_date}" "${short_ref}" "$(printf 'a%.0s' $(seq 1 40))"
  write_wine_commit "${short_ref}" "${pinned_wine_commit}"
  run_drift_check "${report}" "${output}"
  grep -qx 'drift=false' "${output}" || fail "current checkout reported drift"
  grep -qF 'Result: pinned Proton Experimental recipe is current.' "${report}" \
    || fail "current report did not say the recipe is current"

  before_pkgbuild="$(sha256sum "${pkgbuild}" | awk '{print $1}')"
  before_setup="$(sha256sum "${setup_script}" | awk '{print $1}')"
  run_sync >/dev/null || fail "sync failed for a current checkout"
  [[ "$(sha256sum "${pkgbuild}" | awk '{print $1}')" == "${before_pkgbuild}" ]] \
    || fail "sync modified PKGBUILD for a current checkout"
  [[ "$(sha256sum "${setup_script}" | awk '{print $1}')" == "${before_setup}" ]] \
    || fail "sync modified setup for a current checkout"
  log "Current checkout reports no drift and sync is a no-op"
}

test_drift_sync_updates_pins_and_checksums() {
  local new_date="20261228"
  local new_short="abcdef1"
  local new_wine_commit new_tar_sha new_pkgbuild_sha expected_base
  local report="${temp_root}/report-drift.md"
  local output="${temp_root}/output-drift"
  local tar_root="${temp_root}/tar-root"

  if [[ "${new_date}" == "${pinned_date}" ]]; then
    new_date="20261229"
  fi
  new_wine_commit="$(printf 'abcdef1%.0s' $(seq 1 6) | cut -c1-40)"
  expected_base="experimental-${pinned_version}-${new_date}-x86_64"

  write_proton_commit "${pinned_version}" "${new_date}" "${new_short}" "$(printf 'b%.0s' $(seq 1 40))"
  write_wine_commit "${new_short}" "${new_wine_commit}"
  mkdir -p "${tar_root}/wine-${new_wine_commit}"
  printf 'fixture\n' > "${tar_root}/wine-${new_wine_commit}/COPYING.LIB"
  tar -czf "${archive_dir}/${new_wine_commit}.tar.gz" -C "${tar_root}" "wine-${new_wine_commit}"
  new_tar_sha="$(sha256sum "${archive_dir}/${new_wine_commit}.tar.gz" | awk '{print $1}')"

  run_drift_check "${report}" "${output}"
  grep -qx 'drift=true' "${output}" || fail "new Proton build did not report drift"
  grep -qF 'Wine commit differs' "${report}" || fail "drift report did not mention the Wine commit"
  grep -qF 'Proton Experimental snapshot differs' "${report}" \
    || fail "drift report did not mention the Proton snapshot"

  run_sync >/dev/null || fail "sync failed for a drifted checkout"
  bash -n "${pkgbuild}" || fail "synced PKGBUILD has invalid syntax"

  [[ "$(bash -c 'source "$1"; printf "%s" "${pkgver}"' _ "${pkgbuild}")" == "${pinned_version}.${new_date}" ]] \
    || fail "sync did not update pkgver"
  [[ "$(bash -c 'source "$1"; printf "%s" "${pkgrel}"' _ "${pkgbuild}")" == "1" ]] \
    || fail "sync did not reset pkgrel"
  [[ "$(bash -c 'source "$1"; printf "%s" "${_wine_commit}"' _ "${pkgbuild}")" == "${new_wine_commit}" ]] \
    || fail "sync did not update _wine_commit"
  grep -qF "readonly expected_base_version=\"${expected_base}\"" "${setup_script}" \
    || fail "sync did not update expected_base_version"

  [[ "$(awk '/^sha256sums=\(/{inside=1; next} inside && /^\)/{exit} inside {gsub(/["[:space:]]/, ""); if (++entry == 1) print}' "${pkgbuild}")" == "${new_tar_sha}" ]] \
    || fail "sync did not update the Wine tarball checksum"
  new_pkgbuild_sha="$(sha256sum "${setup_script}" | awk '{print $1}')"
  [[ "$(awk '/^sha256sums=\(/{inside=1; next} inside && /^\)/{exit} inside {gsub(/["[:space:]]/, ""); if (++entry == 4) print}' "${pkgbuild}")" == "${new_pkgbuild_sha}" ]] \
    || fail "sync did not update the setup script checksum"
  log "Drift sync updates pkgver, Wine commit, snapshot, and checksums"
}

test_setup_is_idempotent_and_refreshes_on_patch_change() {
  local fake_home="${temp_root}/setup-home"
  local fake_steam="${fake_home}/.local/share/Steam"
  local base="${fake_steam}/steamapps/common/Proton - Experimental"
  local stage="${temp_root}/setup-stage"
  local target="${fake_steam}/compatibilitytools.d/Proton-Veldmuis"
  local first_marker second_marker third_marker first_mtime second_mtime output expected_base

  expected_base="$(sed -n 's/^readonly expected_base_version="\([^"]*\)"$/\1/p' "${setup_script}")"
  [[ -n "${expected_base}" ]] || fail "setup script has no expected_base_version"
  mkdir -p "${base}/files/bin" "${base}/files/lib/wine/x86_64-unix" \
    "${stage}/files/bin" "${stage}/files/lib/wine/x86_64-unix"
  printf '1797844437 %s\n' "${expected_base}" > "${base}/version"
  printf '#!/bin/sh\n' > "${base}/proton"
  printf 'base-wineserver\n' > "${base}/files/bin/wineserver"
  printf 'base-ntdll\n' > "${base}/files/lib/wine/x86_64-unix/ntdll.so"
  printf 'staged-wineserver-1\n' > "${stage}/files/bin/wineserver"
  printf 'staged-ntdll-1\n' > "${stage}/files/lib/wine/x86_64-unix/ntdll.so"
  chmod +x "${base}/proton"

  HOME="${fake_home}" \
  VELDMUIS_PROTON_STEAM_ROOT="${fake_steam}" \
  VELDMUIS_PROTON_STAGE_DIR="${stage}" \
    "${setup_script}" --quiet || fail "initial setup failed"
  [[ -f "${target}/compatibilitytool.vdf" ]] || fail "setup did not write compatibilitytool.vdf"
  [[ -f "${target}/.veldmuis-proton" ]] || fail "setup did not write the marker"
  first_marker="$(cat "${target}/.veldmuis-proton")"
  [[ "$(printf '%s\n' "${first_marker}" | wc -l)" -eq 2 ]] \
    || fail "setup marker does not record base snapshot and staged files"
  first_mtime="$(stat -c %Y "${target}")"

  sleep 1
  output="$(HOME="${fake_home}" \
    VELDMUIS_PROTON_STEAM_ROOT="${fake_steam}" \
    VELDMUIS_PROTON_STAGE_DIR="${stage}" \
    "${setup_script}" --quiet)"
  second_marker="$(cat "${target}/.veldmuis-proton")"
  [[ "${second_marker}" == "${first_marker}" ]] || fail "idempotent setup changed the marker"
  [[ -z "${output}" ]] || fail "quiet idempotent setup printed: ${output}"
  second_mtime="$(stat -c %Y "${target}")"
  [[ "${second_mtime}" == "${first_mtime}" ]] || fail "idempotent setup replaced the tool"

  printf 'staged-wineserver-2\n' > "${stage}/files/bin/wineserver"
  HOME="${fake_home}" \
  VELDMUIS_PROTON_STEAM_ROOT="${fake_steam}" \
  VELDMUIS_PROTON_STAGE_DIR="${stage}" \
    "${setup_script}" --quiet || fail "refreshing setup failed"
  third_marker="$(cat "${target}/.veldmuis-proton")"
  [[ "${third_marker}" != "${first_marker}" ]] || fail "setup did not refresh the marker"
  grep -qF 'staged-wineserver-2' "${target}/files/bin/wineserver" \
    || fail "setup did not overlay the new staged wineserver"
  log "Setup is idempotent for current tools and refreshes when staged files change"
}

test_current_reports_no_drift_and_sync_is_noop
test_drift_sync_updates_pins_and_checksums
test_setup_is_idempotent_and_refreshes_on_patch_change

printf '[check-proton-recipe] Proton recipe drift detection, sync, and setup helpers verified.\n'
