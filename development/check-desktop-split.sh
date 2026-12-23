#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

fail() {
  printf '[check-desktop-split] ERROR: %s\n' "$*" >&2
  exit 1
}

array_values() {
  local pkgbuild="$1"
  local array_name="$2"
  bash -c 'source "$1"; declare -n values="$2"; printf "%s\n" "${values[@]}"' _ "${pkgbuild}" "${array_name}"
}

require_dep() {
  local pkgbuild="$1"
  local dep="$2"
  grep -qxF -- "${dep}" <<<"$(array_values "${pkgbuild}" depends)" || fail "${pkgbuild} does not depend on ${dep}"
}

forbid_dep() {
  local pkgbuild="$1"
  local dep="$2"
  if grep -qxF -- "${dep}" <<<"$(array_values "${pkgbuild}" depends)"; then
    fail "${pkgbuild} still depends on ${dep}"
  fi
}

require_optdep() {
  local pkgbuild="$1"
  local dep="$2"
  grep -qF -- "${dep}" <<<"$(array_values "${pkgbuild}" optdepends)" || fail "${pkgbuild} lacks optdepend ${dep}"
}

app_deps=(
  firefox
  dolphin
  ark
  kate
  gwenview
  kcalc
  filelight
  plasma-systemmonitor
  partitionmanager
  spectacle
  okular
)

for dep in "${app_deps[@]}"; do
  require_dep packages/veldmuis-apps/PKGBUILD "${dep}"
  forbid_dep packages/veldmuis-desktop-kde/PKGBUILD "${dep}"
done

require_dep packages/veldmuis-desktop/PKGBUILD veldmuis-desktop-kde
require_dep packages/veldmuis-desktop/PKGBUILD veldmuis-apps
grep -qF '"veldmuis-apps"' development/package-manifest.sh || fail "package manifest is missing veldmuis-apps"

forbid_dep packages/veldmuis-sync/PKGBUILD firefox
require_optdep packages/veldmuis-sync/PKGBUILD "firefox:"

grep -qF 'veldmuis-apps' docs/packages.md || fail "docs/packages.md is missing the apps split"
grep -qF 'optional dependency' docs/packages.md || fail "docs/packages.md is missing the Firefox optdepend note"
grep -qF 'WebKitGTK' docs/packages.md || fail "docs/packages.md is missing the terminal/WebKitGTK note"
grep -qF 'Konsole' docs/packages.md || fail "docs/packages.md is missing the terminal note"

printf '[check-desktop-split] desktop runtime/app split and optional Firefox sync dependency verified\n'
