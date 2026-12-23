#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

fail() {
  printf '[check-fresh-install-basics] ERROR: %s\n' "$*" >&2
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

require_text() {
  local file="$1"
  local text="$2"
  grep -qF -- "${text}" "${file}" || fail "${file} is missing: ${text}"
}

for dep in man-db less noto-fonts-cjk; do
  require_dep packages/veldmuis-common/PKGBUILD "${dep}"
done
require_dep packages/veldmuis-base/PKGBUILD zram-generator
require_text packages/veldmuis-base/PKGBUILD "etc/systemd/zram-generator.conf"
require_text packages/veldmuis-base/zram-generator.conf "zram-size = min(ram / 2, 4096)"
require_text packages/veldmuis-base/zram-generator.conf "compression-algorithm = zstd"
[[ ! -e archiso/veldmuis/airootfs/etc/systemd/zram-generator.conf ]] || fail "duplicate live zram config remains"

for text in man-db less noto-fonts-cjk zram-generator noto-fonts-cjk base-devel; do
  require_text docs/packages.md "${text}"
done
for text in "zram" "hibernation"; do
  require_text docs/installing.md "${text}"
done

printf '[check-fresh-install-basics] manual pages, pager, CJK fonts, and zram defaults verified\n'
