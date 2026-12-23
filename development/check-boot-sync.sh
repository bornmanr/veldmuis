#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sync_script="${repo_root}/packages/veldmuis-boot/veldmuis-kernel-install-sync"
work_root="$(mktemp -d)"
trap 'rm -rf "${work_root}"' EXIT

fail() {
  printf '[check-boot-sync] ERROR: %s\n' "$*" >&2
  exit 1
}

assert_file() {
  [[ -f "$1" ]] || fail "missing file: $1"
}

assert_contains() {
  local file="$1"
  local expected="$2"
  grep -qF -- "${expected}" "${file}" || fail "${file} does not contain: ${expected}"
}

bin_dir="${work_root}/bin"
mkdir -p "${bin_dir}"

cat >"${bin_dir}/kernel-install" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  inspect)
    printf '{"Layout":"bls","BootRoot":"%s","EntryToken":"%s"}\n' \
      "${FAKE_BOOT_ROOT}" "${FAKE_ENTRY_TOKEN}"
    ;;
  add)
    version="$2"
    mkdir -p "${FAKE_BOOT_ROOT}/loader/entries" "${FAKE_BOOT_ROOT}/${FAKE_ENTRY_TOKEN}/${version}"
    printf 'title Veldmuis Linux\noptions root=UUID=test\nlinux /%s/%s/linux\ninitrd /%s/%s/initrd\n' \
      "${FAKE_ENTRY_TOKEN}" "${version}" "${FAKE_ENTRY_TOKEN}" "${version}" \
      >"${FAKE_BOOT_ROOT}/loader/entries/${FAKE_ENTRY_TOKEN}-${version}.conf"
    printf '%s\n' "${version}" >>"${FAKE_KERNEL_INSTALL_LOG}"
    ;;
esac
EOF
chmod +x "${bin_dir}/kernel-install"

cat >"${bin_dir}/mkinitcpio" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
kernel=""
out=""
while (($# > 0)); do
  case "$1" in
    -k)
      kernel="$2"
      shift 2
      ;;
    -g)
      out="$2"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[[ -n "${kernel}" && -n "${out}" ]] || exit 1
printf 'fallback initramfs\n' >"${out}"
printf '%s %s\n' "${kernel}" "${out}" >>"${FAKE_MKINITCPIO_LOG}"
EOF
chmod +x "${bin_dir}/mkinitcpio"

cmdline_file="${work_root}/cmdline"
machine_id_file="${work_root}/machine-id"
proc_cmdline_file="${work_root}/proc-cmdline"
mkinitcpio_config="${work_root}/mkinitcpio.conf"
kernel_install_log="${work_root}/kernel-install.log"
mkinitcpio_log="${work_root}/mkinitcpio.log"
printf 'root=UUID=test quiet rw\n' >"${cmdline_file}"
printf 'machine-id-value\n' >"${machine_id_file}"
: >"${proc_cmdline_file}"
: >"${mkinitcpio_config}"
: >"${kernel_install_log}"
: >"${mkinitcpio_log}"

run_sync() {
  local boot_root="$1"
  local modules_root="$2"
  FAKE_BOOT_ROOT="${boot_root}" \
  FAKE_ENTRY_TOKEN="machine-id-value" \
  FAKE_KERNEL_INSTALL_LOG="${kernel_install_log}" \
  FAKE_MKINITCPIO_LOG="${mkinitcpio_log}" \
  KERNEL_INSTALL_BIN="${bin_dir}/kernel-install" \
  MKINITCPIO_BIN="${bin_dir}/mkinitcpio" \
  MKINITCPIO_CONFIG="${mkinitcpio_config}" \
  VELDMUIS_KERNEL_CMDLINE="${cmdline_file}" \
  VELDMUIS_MACHINE_ID_FILE="${machine_id_file}" \
  VELDMUIS_PROC_CMDLINE="${proc_cmdline_file}" \
  VELDMUIS_MODULES_ROOT="${modules_root}" \
    bash "${sync_script}"
}

boot_root="${work_root}/boot"
modules_root="${work_root}/modules"
mkdir -p "${boot_root}/loader/entries" "${boot_root}/machine-id-value/6.1-arch1-1" \
  "${modules_root}/6.1-arch1-1"
printf 'linux\n' >"${modules_root}/6.1-arch1-1/pkgbase"
: >"${modules_root}/6.1-arch1-1/vmlinuz"
: >"${boot_root}/vmlinuz-linux"
: >"${boot_root}/initramfs-linux.img"
: >"${boot_root}/amd-ucode.img"
cat >"${boot_root}/loader/loader.conf" <<'EOF'
default machine-id-value*
timeout 3
console-mode keep
EOF
cat >"${boot_root}/loader/entries/machine-id-value-6.1-arch1-1.conf" <<'EOF'
title Veldmuis Linux
linux /machine-id-value/6.1-arch1-1/linux
initrd /machine-id-value/6.1-arch1-1/initrd
options root=UUID=test
EOF

run_sync "${boot_root}" "${modules_root}"
assert_file "${boot_root}/loader/entries/veldmuis-linux.conf"
assert_file "${boot_root}/loader/entries/veldmuis-linux-fallback.conf"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "title      Veldmuis Linux"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "sort-key   veldmuis"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "linux      /vmlinuz-linux"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "initrd     /amd-ucode.img"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "initrd     /initramfs-linux.img"
assert_contains "${boot_root}/loader/entries/veldmuis-linux.conf" "options    root=UUID=test quiet rw systemd.machine_id=machine-id-value"
assert_contains "${boot_root}/loader/entries/veldmuis-linux-fallback.conf" "initrd     /initramfs-linux-fallback.img"
assert_contains "${boot_root}/loader/loader.conf" "default veldmuis-linux.conf"
assert_contains "${boot_root}/loader/loader.conf" "timeout 3"
[[ ! -e "${boot_root}/loader/entries/machine-id-value-6.1-arch1-1.conf" ]] || fail "kernel-install entry was not removed"
[[ ! -d "${boot_root}/machine-id-value/6.1-arch1-1" ]] || fail "kernel-install artifact directory was not removed"
[[ "$(wc -l <"${mkinitcpio_log}")" -eq 1 ]] || fail "expected one fallback initramfs build"
grep -q '^6.1-arch1-1 ' "${mkinitcpio_log}" || fail "mkinitcpio did not receive the kernel version"

mkdir -p "${modules_root}/6.1-lts"
printf 'linux-lts\n' >"${modules_root}/6.1-lts/pkgbase"
: >"${modules_root}/6.1-lts/vmlinuz"
: >"${boot_root}/vmlinuz-linux-lts"
: >"${boot_root}/initramfs-linux-lts.img"
printf 'default @saved\ntimeout 3\nconsole-mode keep\n' >"${boot_root}/loader/loader.conf"

run_sync "${boot_root}" "${modules_root}"
assert_file "${boot_root}/loader/entries/veldmuis-linux-lts.conf"
assert_file "${boot_root}/loader/entries/veldmuis-linux-lts-fallback.conf"
assert_contains "${boot_root}/loader/entries/veldmuis-linux-lts.conf" "title      Veldmuis Linux (LTS)"
assert_contains "${boot_root}/loader/entries/veldmuis-linux-lts.conf" "sort-key   veldmuis-linux-lts"
assert_contains "${boot_root}/loader/entries/veldmuis-linux-lts.conf" "linux      /vmlinuz-linux-lts"
assert_contains "${boot_root}/loader/loader.conf" "default @saved"
[[ "$(wc -l <"${mkinitcpio_log}")" -eq 2 ]] || fail "expected a fallback build for linux-lts"

sleep 1
touch "${boot_root}/vmlinuz-linux" "${boot_root}/initramfs-linux.img"
printf 'default veldmuis-linux-lts.conf\ntimeout 3\n' >"${boot_root}/loader/loader.conf"

run_sync "${boot_root}" "${modules_root}"
assert_contains "${boot_root}/loader/loader.conf" "default veldmuis-linux-lts.conf"
[[ "$(wc -l <"${mkinitcpio_log}")" -eq 3 ]] || fail "expected only the refreshed linux fallback to be built"

rm -rf "${modules_root}/6.1-lts" "${boot_root}/vmlinuz-linux-lts" \
  "${boot_root}/initramfs-linux-lts.img" "${boot_root}/initramfs-linux-lts-fallback.img"
printf 'default @saved\ntimeout 3\n' >"${boot_root}/loader/loader.conf"

run_sync "${boot_root}" "${modules_root}"
[[ ! -e "${boot_root}/loader/entries/veldmuis-linux-lts.conf" ]] || fail "stale linux-lts entry was not pruned"
[[ ! -e "${boot_root}/loader/entries/veldmuis-linux-lts-fallback.conf" ]] || fail "stale linux-lts fallback entry was not pruned"
assert_file "${boot_root}/loader/entries/veldmuis-linux.conf"
assert_contains "${boot_root}/loader/loader.conf" "default @saved"

rm -f "${boot_root}/loader/loader.conf"
run_sync "${boot_root}" "${modules_root}"
assert_file "${boot_root}/loader/loader.conf"
assert_contains "${boot_root}/loader/loader.conf" "default veldmuis-linux.conf"
assert_contains "${boot_root}/loader/loader.conf" "timeout 3"
assert_contains "${boot_root}/loader/loader.conf" "console-mode keep"

non_static_boot="${work_root}/efi"
non_static_modules="${work_root}/non-static-modules"
mkdir -p "${non_static_boot}" "${non_static_modules}/6.1-arch1-1"
printf 'linux\n' >"${non_static_modules}/6.1-arch1-1/pkgbase"
: >"${non_static_modules}/6.1-arch1-1/vmlinuz"
: >"${kernel_install_log}"

run_sync "${non_static_boot}" "${non_static_modules}"
assert_file "${non_static_boot}/loader/entries/machine-id-value-6.1-arch1-1.conf"
[[ "$(wc -l <"${kernel_install_log}")" -eq 1 ]] || fail "kernel-install fallback path was not used"
[[ ! -e "${non_static_boot}/loader/loader.conf" ]] || fail "loader.conf should not be created for kernel-install entries"

printf '[check-boot-sync] boot entries, fallbacks, defaults, and kernel-install fallback verified\n'
