#!/usr/bin/env bash

# shellcheck disable=SC2154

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
