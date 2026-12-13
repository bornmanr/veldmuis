#!/usr/bin/env bash

# The set of packages the full offline repository must contain.
#
# It is the union of every package the installer can request, including all
# graphics choices, both microcodes and every optional row. It lives here rather
# than in the installed `installer-package-sets.sh` because the ISO does not
# need it: the bootstrap only ever asks for one selection, while the repository
# builder has to carry every selection at once.
#
# Source this file after `packages/veldmuis-calamares-config/installer-package-sets.sh`.
#
# ShellCheck analyzes this file in isolation and cannot see those arrays.
# shellcheck disable=SC2154

# Prints one package name per line.
offline_installer_seed_packages() {
  printf '%s\n' \
    "${veldmuis_installer_base_packages[@]}" \
    "${veldmuis_installer_cpu_amd_packages[@]}" \
    "${veldmuis_installer_cpu_intel_packages[@]}" \
    "${veldmuis_installer_graphics_all_open_source_packages[@]}" \
    "${veldmuis_installer_graphics_amd_open_source_packages[@]}" \
    "${veldmuis_installer_graphics_intel_open_source_packages[@]}" \
    "${veldmuis_installer_graphics_nvidia_open_source_packages[@]}" \
    "${veldmuis_installer_graphics_nvidia_580xx_packages[@]}" \
    "${veldmuis_installer_discord_packages[@]}" \
    "${veldmuis_installer_downloads_packages[@]}" \
    "${veldmuis_installer_sync_packages[@]}" \
    "${veldmuis_installer_development_packages[@]}" \
    "${veldmuis_installer_dotfiles_packages[@]}" \
    "${veldmuis_installer_opencode_packages[@]}" \
    "${veldmuis_installer_codex_packages[@]}" \
    "${veldmuis_installer_muis_packages[@]}" \
    "${veldmuis_installer_video_wallpaper_packages[@]}" \
    "${veldmuis_installer_wallpaper_engine_packages[@]}" | \
    awk 'NF && !seen[$0]++'
}
