#!/usr/bin/env bash
# shellcheck disable=SC2034

veldmuis_core_package_order=(
  "calamares"
  "veldmuis-calamares-config"
  "veldmuis-keyring"
  "veldmuis-mirrorlist"
  "veldmuis-lsb-release"
  "veldmuis-release"
  "veldmuis-base"
  "veldmuis-common"
  "veldmuis-boot"
  "veldmuis-displaymanager"
  "veldmuis-skemer"
  "veldmuis-discord-tray"
  "veldmuis-desktop-kde"
  "veldmuis-apps"
  "veldmuis-dotfiles"
  "veldmuis-sync"
  "veldmuis-multimedia"
  "veldmuis-branding"
  "veldmuis-desktop"
)

veldmuis_extra_package_order=(
  "veldmuis-proton"
  "veldmuis-nvidia-legacy"
  "veldmuis-video-wallpaper"
  "veldmuis-wallpaper-engine"
)

veldmuis_package_order=(
  "${veldmuis_core_package_order[@]}"
  "${veldmuis_extra_package_order[@]}"
)
