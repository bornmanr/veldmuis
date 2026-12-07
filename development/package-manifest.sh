#!/usr/bin/env bash
# shellcheck disable=SC2034

# Sourced by package build and repo publication helpers.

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
  "veldmuis-muis"
  "veldmuis-skemer"
  "veldmuis-desktop-kde"
  "veldmuis-dotfiles"
  "veldmuis-development"
  "veldmuis-sync"
  "veldmuis-multimedia"
  "veldmuis-branding"
  "veldmuis-desktop"
)

veldmuis_extra_package_order=(
  "veldmuis-nvidia-legacy"
  "plasma6-wallpapers-smart-video-wallpaper-reborn"
  "wallpaper-engine-kde-plugin"
)

veldmuis_package_order=(
  "${veldmuis_core_package_order[@]}"
  "${veldmuis_extra_package_order[@]}"
)
