#!/usr/bin/env bash

# Installing the target system in phases lets the installer report progress
# during the long package download instead of sitting on a single opaque job.
# Each phase is a separate Calamares job (see settings.conf) that calls this
# script with its phase name; "all" runs every phase in one go and is kept for
# manual runs.
#
# The plan step "<phase> plan" resolves the packages of an install phase,
# including dependencies, and writes a <phase>.tsv plan (package, download
# bytes, installed bytes) into the state directory. The Calamares job in
# modules/veldmuis-bootstrap/main.py calls that step before each phase and
# turns the moving byte counters into progress-bar movement.

set -euo pipefail

phase="${1:-all}"
target_root="${2:-}"
graphics_choice="${3:-all-open-source}"
extras_choice="${4:-}"
plan_phase="${5:-}"
veldmuis_mirrorlist="/etc/pacman.d/veldmuis-mirrorlist"
live_repo_root="/opt/veldmuis/repo"
offline_marker="/etc/veldmuis/offline-install"
offline_manifest="${live_repo_root}/manifests/veldmuis-offline-packages.tsv"
offline_build_info="${live_repo_root}/manifests/veldmuis-offline-build.txt"
installer_package_sets="/usr/lib/veldmuis/installer-package-sets.sh"
state_dir="/tmp/veldmuis-calamares"
pacman_conf="${state_dir}/pacman.conf"
arch_mirrorlist="${state_dir}/mirrorlist"
skipped_log="/tmp/veldmuis-calamares-skipped.log"
log_file="/tmp/veldmuis-calamares-bootstrap.log"
target_db_path="${target_root}/var/lib/pacman"
target_cache_path="${target_root}/var/cache/pacman/pkg"

# Extra pacman arguments for firmware packages that are not downloaded because
# no device of that vendor is present.
declare -ag firmware_assume_args=()

log() {
  printf '[veldmuis-calamares-bootstrap] %s %s\n' "$(date +%H:%M:%S)" "$*"
}

die() {
  printf '[veldmuis-calamares-bootstrap] ERROR: %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

cleanup() {
  rm -rf "${state_dir}"
}

write_live_arch_mirrorlist() {
  install -d -m700 "${state_dir}"
  arch_mirrorlist="${state_dir}/mirrorlist"

  if [[ ! -f /etc/pacman.d/mirrorlist ]]; then
    log "Live Arch mirrorlist is missing; the installed system will have none"
    return 1
  fi

  awk '
    /^[[:space:]]*Server[[:space:]]*=/ {
      sub(/^[[:space:]]*/, "")
      print
      found = 1
    }
    END { exit found ? 0 : 1 }
  ' /etc/pacman.d/mirrorlist >"${arch_mirrorlist}" || {
    log "Live Arch mirrorlist has no active Server entries"
    return 1
  }

  chmod 644 "${arch_mirrorlist}"
  log "Using active Arch mirrors from the live mirrorlist"
}

offline_build_value() {
  local key="$1"

  awk -F= -v wanted="${key}" '$1 == wanted { print substr($0, index($0, "=") + 1); exit }' \
    "${offline_build_info}"
}

# The installation never contacts a mirror: every package comes from the
# repositories embedded in the image. This only proves that they are present,
# signed with the release key, and match the manifest recorded at build time.
validate_offline_repository() {
  local repo_name=""
  local repo_db=""
  local expected_hash=""
  local actual_hash=""
  local expected_count=""
  local actual_count=""

  [[ -f "${offline_marker}" ]] || \
    die "This image does not carry an offline installer repository (${offline_marker} is missing)."

  for repo_name in veldmuis-core veldmuis-extra veldmuis-offline; do
    repo_db="${live_repo_root}/${repo_name}/os/x86_64/${repo_name}.db.tar.gz"
    [[ -s "${repo_db}" && -s "${repo_db}.sig" ]] || \
      die "Embedded repository database or signature is missing: ${repo_name}"
    gpgv --keyring /usr/share/pacman/keyrings/veldmuis.gpg \
      "${repo_db}.sig" "${repo_db}" >/dev/null 2>&1 || \
      die "Embedded repository signature is invalid: ${repo_name}"
  done

  [[ -s "${offline_manifest}" && -s "${offline_build_info}" ]] || \
    die "Embedded repository manifest or build record is missing."

  expected_hash="$(offline_build_value offline_manifest_sha256)"
  actual_hash="$(sha256sum "${offline_manifest}" | awk '{ print $1 }')"
  [[ -n "${expected_hash}" && "${expected_hash}" == "${actual_hash}" ]] || \
    die "Embedded repository manifest checksum is invalid."

  expected_count="$(offline_build_value offline_package_count)"
  actual_count="$(
    awk -f "${live_repo_root}/count-offline-manifest-packages.awk" "${offline_manifest}"
  )"
  [[ "${expected_count}" =~ ^[1-9][0-9]*$ && "${expected_count}" == "${actual_count}" ]] || \
    die "Embedded repository package count is invalid."

  log "Embedded repository verified: ${expected_count} Arch packages plus the Veldmuis repositories"
}

normalize_graphics_choice() {
  case "${graphics_choice}" in
    all-open-source|amd-open-source|intel-open-source|nvidia-open-source|nvidia-580xx-dkms)
      ;;
    "")
      graphics_choice="all-open-source"
      ;;
    *)
      log "Unknown graphics choice '${graphics_choice}', defaulting to all-open-source"
      graphics_choice="all-open-source"
      ;;
  esac
}

# Extras tokens accepted by the installer UI. Every token maps to exactly one
# selectable row.
normalize_extras_choice() {
  local extra
  local -a extras=()
  local -a validated=()

  [[ -n "${extras_choice}" ]] || return 0

  IFS=',' read -r -a extras <<<"${extras_choice}"
  for extra in "${extras[@]}"; do
    case "${extra}" in
      steam|lutris|discord|qbittorrent|syncthing|code|dotfiles|muis|opencode|codex|video-wallpaper|wallpaper-engine)
        validated+=("${extra}")
        ;;
      ""|None)
        ;;
      *)
        log "Unknown extras choice '${extra}', ignoring it"
        ;;
    esac
  done

  extras_choice="$(printf '%s\n' "${validated[@]}" | awk 'NF && !seen[$0]++' | paste -sd, -)"
}

extras_has() {
  [[ ",${extras_choice}," == *",$1,"* ]]
}

has_non_loopback_nameserver() {
  local resolver_path="$1"

  awk '
    $1 == "nameserver" && $2 !~ /^(127\.|::1$|0\.0\.0\.0$)/ { found=1 }
    END { exit found ? 0 : 1 }
  ' "${resolver_path}"
}

pick_resolver_source() {
  local candidate

  for candidate in \
    /run/systemd/resolve/resolv.conf \
    /run/NetworkManager/no-stub-resolv.conf \
    /run/NetworkManager/resolv.conf \
    /etc/resolv.conf
  do
    [[ -f "${candidate}" ]] || continue
    if has_non_loopback_nameserver "${candidate}"; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  return 1
}

write_pacman_conf() {
  install -d -m700 "${state_dir}"
  pacman_conf="${state_dir}/pacman.conf"

  # Local sources only. There is deliberately no Arch mirror section and no
  # Veldmuis mirrorlist include: an installation must not depend on, or
  # silently fall back to, the network.
  cat >"${pacman_conf}" <<EOF
[options]
HoldPkg = pacman glibc
Architecture = auto
CheckSpace
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5

[veldmuis-core]
SigLevel = Required DatabaseRequired
Server = file://${live_repo_root}/veldmuis-core/os/\$arch

[veldmuis-extra]
SigLevel = Required DatabaseRequired
Server = file://${live_repo_root}/veldmuis-extra/os/\$arch

[veldmuis-offline]
SigLevel = Required DatabaseRequired
Server = file://${live_repo_root}/veldmuis-offline/os/\$arch
EOF
}

ensure_pacman_conf() {
  if [[ -s "${pacman_conf}" ]]; then
    log "Reusing the prepared pacman configuration"
    return 0
  fi

  write_pacman_conf
}

# pacman against the target root, with the prepared configuration, the live
# keyring (populated in the prepare phase) and the target's own package cache.
# This replaces pacstrap so later phases can reuse the databases that prepare
# already synchronized and pass "--needed" and "--assume-installed".
target_pacman() {
  pacman \
    --root "${target_root}" \
    --dbpath "${target_db_path}" \
    --config "${pacman_conf}" \
    --gpgdir /etc/pacman.d/gnupg \
    --cachedir "${target_cache_path}" \
    "$@"
}

# Package scriptlets run chrooted into the target, so the same pseudo file
# systems that pacstrap used to mount have to be available while packages are
# installed. Each install phase sets them up and removes them again.
target_chroot_setup() {
  local efivars="${target_root}/sys/firmware/efi/efivars"

  install -d -m755 "${target_root}/proc" "${target_root}/sys" "${target_root}/dev" \
    "${target_root}/dev/pts" "${target_root}/dev/shm" "${target_root}/run" "${target_root}/tmp"

  mountpoint -q "${target_root}/proc" || \
    mount -t proc proc "${target_root}/proc" -o nosuid,noexec,nodev
  mountpoint -q "${target_root}/sys" || \
    mount -t sysfs sys "${target_root}/sys" -o nosuid,noexec,nodev,ro
  if [[ -d "${efivars}" ]] && ! mountpoint -q "${efivars}"; then
    mount -t efivarfs efivarfs "${efivars}" 2>/dev/null || true
  fi
  mountpoint -q "${target_root}/dev" || \
    mount -t devtmpfs udev "${target_root}/dev" -o mode=0755,nosuid
  mountpoint -q "${target_root}/dev/pts" || \
    mount -t devpts devpts "${target_root}/dev/pts" -o mode=0620,gid=5,nosuid,noexec
  mountpoint -q "${target_root}/dev/shm" || \
    mount -t tmpfs shm "${target_root}/dev/shm" -o mode=1777,nosuid,nodev
  mountpoint -q "${target_root}/run" || \
    mount --bind --make-private /run "${target_root}/run"
  mountpoint -q "${target_root}/tmp" || \
    mount -t tmpfs tmp "${target_root}/tmp" -o mode=1777,strictatime,nodev,nosuid
}

target_chroot_cleanup() {
  local path

  for path in tmp run dev/shm dev/pts dev sys proc; do
    if mountpoint -q "${target_root}/${path}"; then
      umount -l "${target_root}/${path}" || true
    fi
  done
}

# One database synchronization for the whole install. pacstrap used to run
# "-Sy" again for every phase, re-downloading every repository database.
sync_target_databases() {
  install -d -m755 "${target_db_path}" "${target_cache_path}"
  log "Synchronizing target package databases"
  target_pacman -Sy --noconfirm
}

# Resolve the packages that this phase will actually install, including
# dependencies, without downloading anything. This validates the package names
# before the first byte is fetched, so a bad name fails in seconds instead of
# after a full download.
# Prints the requested packages for a phase that the target repositories can
# still provide. Only the base phase is returned unfiltered, so its resolution
# stays fatal.
available_phase_packages() {
  local phase_name="$1"
  local package_function="$2"
  local name

  if [[ "${phase_name}" == "base" ]]; then
    "${package_function}"
    return 0
  fi

  while IFS= read -r name; do
    [[ -n "${name}" ]] || continue
    target_pacman -Si -- "${name}" >/dev/null 2>&1 && printf '%s\n' "${name}"
  done < <("${package_function}")
}

phase_package_names() {
  local package_function="$1"
  local -a packages=()

  mapfile -t packages < <("${package_function}")
  ((${#packages[@]} > 0)) || return 0

  target_pacman -Sp --print-format '%n' "${firmware_assume_args[@]}" -- "${packages[@]}" | sort -u
}

resolve_package_names() {
  (($# > 0)) || return 0

  target_pacman -Sp --print-format '%n' "${firmware_assume_args[@]}" -- "$@" | sort -u
}

# Write <phase>.tsv with one "name<TAB>download bytes<TAB>installed bytes" line
# per package for the Calamares progress job.
write_phase_plan() {
  local phase="$1"
  local package_function="$2"
  local plan_path="${state_dir}/plan-${phase}.tsv"
  local names_output=""
  local -a names=()
  local -a requested=()

  mapfile -t requested < <(available_phase_packages "${phase}" "${package_function}")
  if ((${#requested[@]} > 0)); then
    names_output="$(resolve_package_names "${requested[@]}")" || \
      die "Could not resolve the package list for the ${phase} phase."
  fi

  : >"${plan_path}"

  if [[ -z "${names_output}" ]]; then
    log "No packages planned for the ${phase} phase"
    return 0
  fi

  mapfile -t names <<<"${names_output}"

  if ! target_pacman -Si -- "${names[@]}" | awk '
    function tobytes(value, fields, number, unit) {
      gsub(/^[ \t]+|[ \t]+$/, "", value)
      split(value, fields, /[ \t]+/)
      number = fields[1] + 0
      unit = fields[2]
      if (unit == "KiB") return number * 1024
      if (unit == "MiB") return number * 1048576
      if (unit == "GiB") return number * 1073741824
      return number
    }

    BEGIN { FS = ":" }

    /^Name[ \t]*:/ {
      name = $2
      gsub(/^[ \t]+|[ \t]+$/, "", name)
    }

    /^Download Size[ \t]*:/ { download = tobytes($2) }

    /^Installed Size[ \t]*:/ {
      installed = tobytes($2)
      if (name != "") {
        printf "%s\t%d\t%d\n", name, download, installed
      }
      name = ""
      download = 0
      installed = 0
    }
  ' >"${plan_path}"; then
    die "Could not resolve package sizes for the ${phase} phase."
  fi

  log "Planned ${#names[@]} packages for the ${phase} phase"
}

# Firmware packages are split per device vendor upstream. Every one of them is
# a dependency of the linux-firmware metapackage, so the ones for hardware that
# is not present are passed to pacman as already installed instead of being
# downloaded.
firmware_vendors() {
  printf '%s\n' amd amdgpu atheros broadcom cirrus intel mediatek nvidia other radeon realtek ti
}

detected_device_vendor_ids() {
  local path
  {
    cat /sys/bus/pci/devices/*/vendor 2>/dev/null || true
    for path in /sys/bus/usb/devices/*/idVendor; do
      cat "${path}" 2>/dev/null || true
    done
  } | tr '[:upper:]' '[:lower:]' | sed 's/^0x//' | grep -E '^[0-9a-f]{4}$' | sort -u || true
}

select_firmware_packages() {
  local ids vendor
  local -a kept=(amd cirrus other)
  local -a skipped=()

  firmware_assume_args=()

  ids="$(detected_device_vendor_ids)"
  if [[ -z "${ids}" ]]; then
    log "Device vendor detection returned nothing; installing every firmware package"
    return 0
  fi

  keep_vendors_for() {
    local id="$1"
    shift
    grep -qxF "${id}" <<<"${ids}" || return 0
    kept+=("$@")
  }

  keep_vendors_for 1002 amdgpu radeon
  keep_vendors_for 10de nvidia
  keep_vendors_for 8086 intel
  keep_vendors_for 168c atheros
  keep_vendors_for 0013 atheros
  keep_vendors_for 14e4 broadcom
  keep_vendors_for 0e8d mediatek
  keep_vendors_for 10ec realtek
  keep_vendors_for 104c ti

  while IFS= read -r vendor; do
    [[ " ${kept[*]} " == *" ${vendor} "* ]] || skipped+=("linux-firmware-${vendor}")
  done < <(firmware_vendors)

  ((${#skipped[@]} == 0)) && return 0

  for vendor in "${skipped[@]}"; do
    firmware_assume_args+=(--assume-installed "${vendor}")
  done
  log "Skipping firmware for absent device vendors: ${skipped[*]}"
}

has_secret_key() {
  local gpgdir="$1"

  gpg --homedir "${gpgdir}" --batch --with-colons -K 2>/dev/null | grep -q '^sec:'
}

target_has_secret_key() {
  arch-chroot "${target_root}" /usr/bin/bash -lc \
    "gpg --homedir /etc/pacman.d/gnupg --batch --with-colons -K 2>/dev/null | grep -q '^sec:'"
}

release_key_id_from_dir() {
  local keyring_dir="$1"
  local trusted_file="${keyring_dir}/veldmuis-trusted"

  [[ -f "${trusted_file}" ]] || return 0

  awk -F: '
    NF && $1 !~ /^#/ {
      print $1
      exit
    }
  ' "${trusted_file}"
}

ensure_keyring_populated() {
  local gpgdir="$1"
  local keyring_dir="$2"
  local label="$3"
  local release_key_id=""

  install -d -m700 "${gpgdir}"

  if ! has_secret_key "${gpgdir}"; then
    log "Initializing ${label} pacman keyring"
    pacman-key --gpgdir "${gpgdir}" --init
  fi

  log "Populating ${label} pacman keyring with Arch and Veldmuis signing keys"
  pacman-key --gpgdir "${gpgdir}" --populate-from "${keyring_dir}" --populate archlinux veldmuis
  log "Updating ${label} pacman trust database"
  pacman-key --gpgdir "${gpgdir}" --updatedb

  release_key_id="$(release_key_id_from_dir "${keyring_dir}")"
  if [[ -n "${release_key_id}" ]]; then
    log "Locally signing the Veldmuis release key in the ${label} keyring"
    pacman-key --gpgdir "${gpgdir}" --lsign-key "${release_key_id}"
  fi
}

ensure_target_keyring_populated() {
  local release_key_id="$1"

  if ! target_has_secret_key; then
    log "Initializing target pacman keyring"
    arch-chroot "${target_root}" pacman-key --init
  fi

  log "Populating target pacman keyring with Arch and Veldmuis signing keys"
  arch-chroot "${target_root}" pacman-key --populate archlinux veldmuis
  log "Updating target pacman trust database"
  arch-chroot "${target_root}" pacman-key --updatedb

  if [[ -n "${release_key_id}" ]]; then
    log "Locally signing the Veldmuis release key in the target keyring"
    arch-chroot "${target_root}" pacman-key --lsign-key "${release_key_id}"
  fi
}

prepare_target_root() {
  local resolver_source=""

  install -d -m755 "${target_root}/etc"
  install -Dm644 /dev/null "${target_root}/etc/vconsole.conf"

  if resolver_source="$(pick_resolver_source)"; then
    log "Copying resolver config from ${resolver_source} into ${target_root}"
    install -Dm644 "${resolver_source}" "${target_root}/etc/resolv.conf"
  else
    # Nothing in the installation needs DNS, so a missing resolver must not
    # stop it. Leave a usable stub for the installed system to replace.
    log "No live resolver config found; writing a placeholder resolv.conf"
    printf 'nameserver 1.1.1.1\n' >"${target_root}/etc/resolv.conf"
  fi
}

# The installed system still updates from the network, so it gets the live
# mirrorlist as a starting point. The installation itself never reads it.
install_target_arch_mirrorlist() {
  if [[ ! -s "${arch_mirrorlist}" ]]; then
    write_live_arch_mirrorlist || {
      log "Live Arch mirrorlist is unavailable; the installed system has none"
      return 0
    }
  fi
  log "Installing Arch mirrorlist into target system"
  install -Dm644 "${arch_mirrorlist}" "${target_root}/etc/pacman.d/mirrorlist"
}

normalize_keyring_permissions() {
  local gpgdir="$1"

  [[ -d "${gpgdir}" ]] || return 0

  chmod 755 "${gpgdir}"

  for dir_name in crls.d openpgp-revocs.d private-keys-v1.d; do
    [[ -d "${gpgdir}/${dir_name}" ]] || continue
    chmod 700 "${gpgdir}/${dir_name}"
  done

  for file_name in pubring.gpg trustdb.gpg gpg.conf gpg-agent.conf tofu.db; do
    [[ -f "${gpgdir}/${file_name}" ]] || continue
    chmod 644 "${gpgdir}/${file_name}"
  done

  [[ -f "${gpgdir}/secring.gpg" ]] && chmod 600 "${gpgdir}/secring.gpg"
}

install_target_packages() {
  (($# > 0)) || return 0

  log "Installing target packages: $*"
  arch-chroot "${target_root}" pacman -S --noconfirm --needed "$@"
}

cpu_microcode_packages() {
  local vendor_id=""

  vendor_id="$(awk -F ': ' '/^vendor_id[[:space:]]*: / { print $2; exit }' /proc/cpuinfo)"

  case "${vendor_id}" in
    AuthenticAMD)
      printf '%s\n' "${veldmuis_installer_cpu_amd_packages[@]}"
      ;;
    GenuineIntel)
      printf '%s\n' "${veldmuis_installer_cpu_intel_packages[@]}"
      ;;
    *)
      ;;
  esac
}

selected_graphics_packages() {
  case "${graphics_choice}" in
    all-open-source)
      printf '%s\n' "${veldmuis_installer_graphics_all_open_source_packages[@]}"
      ;;
    amd-open-source)
      printf '%s\n' "${veldmuis_installer_graphics_amd_open_source_packages[@]}"
      ;;
    intel-open-source)
      printf '%s\n' "${veldmuis_installer_graphics_intel_open_source_packages[@]}"
      ;;
    nvidia-open-source)
      printf '%s\n' "${veldmuis_installer_graphics_nvidia_open_source_packages[@]}"
      ;;
    nvidia-580xx-dkms)
      printf '%s\n' "${veldmuis_installer_graphics_nvidia_580xx_packages[@]}"
      ;;
  esac
}

selected_extras_packages() {
  if extras_has steam; then
    printf '%s\n' "${veldmuis_installer_steam_packages[@]}"
  fi
  if extras_has lutris; then
    printf '%s\n' "${veldmuis_installer_lutris_packages[@]}"
  fi
  if extras_has discord; then
    printf '%s\n' "${veldmuis_installer_discord_packages[@]}"
  fi
  if extras_has qbittorrent; then
    printf '%s\n' "${veldmuis_installer_downloads_packages[@]}"
  fi
  if extras_has syncthing; then
    printf '%s\n' "${veldmuis_installer_sync_packages[@]}"
  fi
  if extras_has code; then
    printf '%s\n' "${veldmuis_installer_development_packages[@]}"
  fi
  if extras_has dotfiles; then
    printf '%s\n' "${veldmuis_installer_dotfiles_packages[@]}"
  fi
  if extras_has muis; then
    printf '%s\n' "${veldmuis_installer_muis_packages[@]}"
  fi
  if extras_has opencode; then
    printf '%s\n' "${veldmuis_installer_opencode_packages[@]}"
  fi
  if extras_has codex; then
    printf '%s\n' "${veldmuis_installer_codex_packages[@]}"
  fi
  if extras_has video-wallpaper; then
    printf '%s\n' "${veldmuis_installer_video_wallpaper_packages[@]}"
  fi
  if extras_has wallpaper-engine; then
    printf '%s\n' "${veldmuis_installer_wallpaper_engine_packages[@]}"
  fi
}

append_packages_from() {
  local package

  while IFS= read -r package; do
    [[ -n "${package}" ]] || continue
    PACKAGE_BATCH+=("${package}")
  done < <("$@")
}

# Packages that turn a bare chroot into a bootable Veldmuis base system.
base_phase_packages() {
  PACKAGE_BATCH=("${veldmuis_installer_base_packages[@]}")
  append_packages_from cpu_microcode_packages
  printf '%s\n' "${PACKAGE_BATCH[@]}"
}

graphics_phase_packages() {
  PACKAGE_BATCH=()
  append_packages_from selected_graphics_packages
  ((${#PACKAGE_BATCH[@]} == 0)) && return 0
  printf '%s\n' "${PACKAGE_BATCH[@]}"
}

extras_phase_packages() {
  PACKAGE_BATCH=()
  append_packages_from selected_extras_packages
  ((${#PACKAGE_BATCH[@]} == 0)) && return 0
  printf '%s\n' "${PACKAGE_BATCH[@]}"
}

validate_environment() {
  [[ -n "${target_root}" ]] || die "Missing target root argument."
  [[ -d "${target_root}" ]] || die "Target root does not exist: ${target_root}"
  [[ -s "${veldmuis_mirrorlist}" ]] || \
    die "Veldmuis mirrorlist is missing from the live environment: ${veldmuis_mirrorlist}"
  [[ -f "${offline_marker}" ]] || \
    die "This image does not carry an offline installer repository."
  [[ -f /usr/share/pacman/keyrings/veldmuis.gpg ]] || \
    die "Veldmuis keyring is missing from the live environment."
  [[ -r "${installer_package_sets}" ]] || \
    die "Installer package-set definition is missing: ${installer_package_sets}"

  # shellcheck source=packages/veldmuis-calamares-config/installer-package-sets.sh
  . "${installer_package_sets}"
}

log_selection() {
  log "Selected graphics choice: ${graphics_choice}"
  log "Selected extras choices: ${extras_choice:-none}"
}

# Mirrors, pacman configuration, target root skeleton and the live keyring. This
# is the only phase that ranks mirrors, so later phases start quickly. It also
# synchronizes the target databases once and resolves the install phases, so the
# progress job has exact byte totals and bad package names fail here.
phase_prepare() {
  normalize_graphics_choice
  normalize_extras_choice
  validate_offline_repository
  write_pacman_conf
  prepare_target_root
  ensure_keyring_populated /etc/pacman.d/gnupg /usr/share/pacman/keyrings live
  sync_target_databases
  select_firmware_packages
  rm -f "${skipped_log}"
  validate_phase_packages
  log_selection
}

# Optional phases must not take the install down: a graphics or Extras package
# that the repositories no longer serve is recorded and skipped.
record_skipped_packages() {
  local label="$1"
  shift
  local package

  install -d -m700 "$(dirname "${skipped_log}")"
  for package in "$@"; do
    printf '%s %s\n' "${label}" "${package}" >>"${skipped_log}"
  done
  log "Skipped ${label} packages are recorded in ${skipped_log}"
}

# Resolve every install phase once, before the first download, so a package that
# does not exist in the repositories fails the install in seconds. Only the base
# phase is fatal: graphics and Extras are optional, so a name the repositories
# no longer serve there is recorded and skipped instead of aborting the install.
validate_phase_packages() {
  local entry phase_name package_function name
  local -a missing=()

  for entry in \
    "base:base_phase_packages" \
    "graphics:graphics_phase_packages" \
    "extras:extras_phase_packages"
  do
    phase_name="${entry%%:*}"
    package_function="${entry#*:}"
    log "Validating packages for the ${phase_name} phase"

    if [[ "${phase_name}" == "base" ]]; then
      phase_package_names "${package_function}" >/dev/null
      continue
    fi

    missing=()
    while IFS= read -r name; do
      [[ -n "${name}" ]] || continue
      target_pacman -Si -- "${name}" >/dev/null 2>&1 || missing+=("${name}")
    done < <("${package_function}")

    ((${#missing[@]} == 0)) && continue

    log "Optional ${phase_name} packages the repositories no longer serve, they will be skipped: ${missing[*]}"
  done
}

# Plan the phase that is about to run, using the target state as it is now, so
# the byte totals match what this phase will actually download. Calamares calls
# this before the phase itself (see modules/veldmuis-bootstrap/main.py).
phase_plan() {
  local target_phase="$1"

  normalize_graphics_choice
  normalize_extras_choice
  ensure_pacman_conf
  select_firmware_packages

  case "${target_phase}" in
    prepare|finalize)
      : >"${state_dir}/plan-${target_phase}.tsv"
      log "No packages planned for the ${target_phase} phase"
      ;;
    base) write_phase_plan base base_phase_packages ;;
    graphics) write_phase_plan graphics graphics_phase_packages ;;
    extras) write_phase_plan extras extras_phase_packages ;;
    *) die "Unknown plan target: ${target_phase}" ;;
  esac
}

install_phase_packages() {
  local label="$1"
  local package_function="$2"
  local mode="${3:-required}"
  local -a packages=()
  local -a available=()
  local -a skipped=()
  local -a failed=()
  local package

  mapfile -t packages < <("${package_function}")

  if ((${#packages[@]} == 0)); then
    log "No packages selected for the ${label} phase"
    return 0
  fi

  if [[ "${mode}" == "optional" ]]; then
    for package in "${packages[@]}"; do
      if target_pacman -Si -- "${package}" >/dev/null 2>&1; then
        available+=("${package}")
      else
        skipped+=("${package}")
      fi
    done
    if ((${#skipped[@]} > 0)); then
      log "Skipping ${label} packages the repositories no longer serve: ${skipped[*]}"
      record_skipped_packages "${label}" "${skipped[@]}"
    fi
    packages=("${available[@]}")
    ((${#packages[@]} > 0)) || return 0
  fi

  log "Installing ${label} packages into ${target_root}: ${packages[*]}"
  target_chroot_setup
  trap target_chroot_cleanup EXIT
  if target_pacman -S --noconfirm --needed "${firmware_assume_args[@]}" -- "${packages[@]}"; then
    target_chroot_cleanup
    trap - EXIT
    return 0
  fi
  target_chroot_cleanup
  trap - EXIT

  if [[ "${mode}" != "optional" ]]; then
    die "Installing the ${label} packages failed."
  fi

  # One broken optional package must not take the whole install down, especially
  # after the base system has already been written.
  log "The ${label} transaction failed; retrying package by package"
  target_chroot_setup
  trap target_chroot_cleanup EXIT
  for package in "${packages[@]}"; do
    target_pacman -S --noconfirm --needed "${firmware_assume_args[@]}" -- "${package}" \
      || failed+=("${package}")
  done
  target_chroot_cleanup
  trap - EXIT

  if ((${#failed[@]} > 0)); then
    log "Skipping ${label} packages that failed to install: ${failed[*]}"
    record_skipped_packages "${label}" "${failed[@]}"
  fi
}

# The base phase installs the desktop closure, which dominates the download.
phase_base() {
  normalize_graphics_choice
  normalize_extras_choice
  ensure_pacman_conf
  select_firmware_packages
  install_phase_packages "base system" base_phase_packages
}

phase_graphics() {
  normalize_graphics_choice
  normalize_extras_choice
  ensure_pacman_conf
  install_phase_packages "graphics" graphics_phase_packages optional
}

phase_extras() {
  normalize_graphics_choice
  normalize_extras_choice
  ensure_pacman_conf
  install_phase_packages "optional extras" extras_phase_packages optional
}

# Target mirrorlist, target keyring and the Veldmuis repository include.
phase_finalize() {
  local release_key_id=""

  normalize_graphics_choice
  normalize_extras_choice
  ensure_pacman_conf

  target_chroot_setup

  release_key_id="$(release_key_id_from_dir /usr/share/pacman/keyrings)"
  install_target_arch_mirrorlist
  ensure_target_keyring_populated "${release_key_id}"
  normalize_keyring_permissions "${target_root}/etc/pacman.d/gnupg"

  if ! grep -qxF 'Include = /etc/pacman.conf.d/veldmuis.conf' "${target_root}/etc/pacman.conf"; then
    printf '\nInclude = /etc/pacman.conf.d/veldmuis.conf\n' >> "${target_root}/etc/pacman.conf"
  fi

  log_selection
  cleanup
}

# Single-shot mode for manual runs: every phase in one job.
phase_all() {
  phase_prepare
  phase_base
  phase_graphics
  phase_extras
  phase_finalize
}

main() {
  require_cmd pacman
  require_cmd pacman-key
  require_cmd gpg
  require_cmd arch-chroot

  # Append so the plan step and the install step of every phase share one log.
  exec > >(tee -a "${log_file}") 2>&1

  validate_environment
  log "Bootstrap phase '${phase}' starting"

  case "${phase}" in
    prepare|base|graphics|extras|finalize)
      "phase_${phase}"
      ;;
    plan)
      phase_plan "${plan_phase}"
      ;;
    all)
      phase_all
      ;;
    *)
      die "Unknown bootstrap phase '${phase}'"
      ;;
  esac

  log "Bootstrap phase '${phase}' complete"
}

main "$@"
