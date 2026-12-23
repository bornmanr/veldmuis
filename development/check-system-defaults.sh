#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

fail() {
  printf '[check-system-defaults] ERROR: %s\n' "$*" >&2
  exit 1
}

require_text() {
  local file="$1"
  local text="$2"
  grep -qF -- "${text}" "${file}" || fail "${file} is missing: ${text}"
}

forbid_text() {
  local file="$1"
  local text="$2"
  if grep -qF -- "${text}" "${file}"; then
    fail "${file} still contains: ${text}"
  fi
}

require_text packages/veldmuis-calamares-config/modules/mount.conf "filesystem: efi"
require_text packages/veldmuis-calamares-config/modules/mount.conf "fmask=0133"
require_text packages/veldmuis-calamares-config/modules/mount.conf "dmask=0022"
forbid_text packages/veldmuis-calamares-config/modules/mount.conf "umask=0077"
require_text packages/veldmuis-calamares-config/veldmuis-calamares-bootstrap.sh "LocalFileSigLevel = Required"
forbid_text packages/veldmuis-calamares-config/veldmuis-calamares-bootstrap.sh "LocalFileSigLevel = Optional"
require_text archiso/veldmuis/airootfs/etc/pacman.conf "LocalFileSigLevel = Required"
forbid_text archiso/veldmuis/airootfs/etc/pacman.conf "LocalFileSigLevel = Optional"
require_text packages/veldmuis-release/veldmuis.conf "LocalFileSigLevel = Required"

require_text packages/veldmuis-calamares-config/modules/initcpiocfg.conf "useSystemdHook: true"
require_text packages/veldmuis-calamares-config/modules/initcpiocfg.conf "source: \"/etc/mkinitcpio.conf\""
require_text packages/veldmuis-boot/veldmuis-kernel-install-sync "systemd.machine_id="
require_text docs/packages.md "sd-encrypt"
require_text docs/packages.md "systemd.machine_id="

require_text packages/veldmuis-desktop-kde/veldmuis-power-profile.service "set balanced"
forbid_text packages/veldmuis-desktop-kde/veldmuis-power-profile.service "set performance"
forbid_text packages/veldmuis-desktop-kde/veldmuis-power-profile.service "grep -q performance"
require_text docs/packages.md "power-profiles-daemon"
require_text docs/packages.md "balanced"

require_text docs/installing.md "fmask=0133"
require_text SECURITY.md "LocalFileSigLevel = Required"

if command -v pacman-conf >/dev/null 2>&1; then
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir}"' EXIT
  printf '[options]\nArchitecture = x86_64\nSigLevel = Required DatabaseOptional\nLocalFileSigLevel = Optional\nInclude = %s/packages/veldmuis-release/veldmuis.conf\n' "${repo_root}" >"${tmp_dir}/pacman.conf"
  local_sig="$(pacman-conf --config "${tmp_dir}/pacman.conf" LocalFileSigLevel 2>/dev/null || true)"
  [[ "${local_sig}" == *PackageRequired* ]] || fail "veldmuis.conf does not override LocalFileSigLevel to Required"
  [[ "${local_sig}" != *PackageOptional* ]] || fail "LocalFileSigLevel remains Optional"
fi

printf '[check-system-defaults] system defaults verified\n'
