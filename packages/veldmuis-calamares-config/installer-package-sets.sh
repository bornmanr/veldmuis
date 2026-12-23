#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Ruanne Bornman
# SPDX-License-Identifier: MIT

# shellcheck disable=SC2034

declare -ag veldmuis_installer_base_packages=(
  veldmuis-desktop
  veldmuis-skemer
)

declare -ag veldmuis_installer_cpu_amd_packages=(
  amd-ucode
)

declare -ag veldmuis_installer_cpu_intel_packages=(
  intel-ucode
)

declare -ag veldmuis_installer_graphics_all_open_source_packages=(
  mesa
  libva-intel-driver
  intel-media-driver
  vulkan-radeon
  lib32-vulkan-radeon
  vulkan-intel
  lib32-vulkan-intel
  vulkan-nouveau
  lib32-vulkan-nouveau
)

declare -ag veldmuis_installer_graphics_amd_open_source_packages=(
  mesa
  vulkan-radeon
  lib32-vulkan-radeon
)

declare -ag veldmuis_installer_graphics_intel_open_source_packages=(
  mesa
  libva-intel-driver
  intel-media-driver
  vulkan-intel
  lib32-vulkan-intel
)

declare -ag veldmuis_installer_graphics_nvidia_open_source_packages=(
  mesa
  vulkan-nouveau
  lib32-vulkan-nouveau
)

declare -ag veldmuis_installer_graphics_nvidia_580xx_packages=(
  veldmuis-nvidia-legacy
)

declare -ag veldmuis_installer_discord_packages=(
  discord
  veldmuis-discord-tray
)

declare -ag veldmuis_installer_downloads_packages=(qbittorrent)

declare -ag veldmuis_installer_video_wallpaper_packages=(
  veldmuis-video-wallpaper
)

declare -ag veldmuis_installer_wallpaper_engine_packages=(
  veldmuis-wallpaper-engine
)

declare -ag veldmuis_installer_sync_packages=(
  veldmuis-sync
)

declare -ag veldmuis_installer_development_packages=(
  code
  github-cli
)

declare -ag veldmuis_installer_dotfiles_packages=(
  veldmuis-dotfiles
)

declare -ag veldmuis_installer_opencode_packages=(opencode)
declare -ag veldmuis_installer_codex_packages=(openai-codex)
