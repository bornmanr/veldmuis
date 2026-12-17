#!/usr/bin/env bash

set -euo pipefail

enable_service_if_present() {
  local unit="$1"

  if [[ -f "/usr/lib/systemd/system/${unit}" || -f "/etc/systemd/system/${unit}" ]]; then
    systemctl enable "${unit}"
  fi
}

if ! id -u live >/dev/null 2>&1; then
  useradd -m -G wheel,audio,video,storage,input -s /usr/bin/bash live
fi

# Allow the live user to log in without a password if the display manager path
# fails. Root starts locked from the airootfs shadow file.
passwd -d live

cat >/etc/plasmalogin.conf <<'EOF'
[Autologin]
User=live
Session=plasma.desktop
Relogin=true
EOF

install -d -m 0750 -o live -g live /home/live
install -d -m 0755 -o live -g live /home/live/Desktop
# Keep the live session unlocked and awake for the whole install: the shipped
# /etc/xdg/kscreenlockerrc would otherwise lock the screen after 10 minutes.
install -d -m 0755 -o live -g live /home/live/.config
chown -R live:live /home/live/.config
install -m 0755 /etc/skel/Desktop/Veldmuis\ Installer.desktop \
  /home/live/Desktop/Veldmuis\ Installer.desktop
chown live:live /home/live/Desktop/Veldmuis\ Installer.desktop
chmod 0755 /home/live/Desktop/Veldmuis\ Installer.desktop
for desktop_entry in \
  "/usr/share/applications/veldmuis-installer-reset.desktop" \
  "/usr/share/applications/veldmuis-collect-logs.desktop"
do
  install -m 0755 "${desktop_entry}" "/home/live/Desktop/$(basename "${desktop_entry}")"
  chown live:live "/home/live/Desktop/$(basename "${desktop_entry}")"
done
chmod 0755 /usr/local/bin/veldmuis-calamares-launcher
chmod 0755 /usr/local/bin/veldmuis-calamares-root-runner
chmod 0755 /usr/local/bin/veldmuis-installer-reset
chmod 0755 /usr/local/bin/veldmuis-collect-logs

install -d -m 0755 /etc/sudoers.d
cat >/etc/sudoers.d/00-live <<'EOF'
live ALL=(ALL:ALL) NOPASSWD: ALL
EOF
chmod 0440 /etc/sudoers.d/00-live

# Debug builds bake an authorized key and enable sshd so a real install can be
# inspected while it runs. VELDMUIS_DEBUG_SSH_PUBKEY is a build-time input and
# release builds never set it; the key file is removed after it is installed.
if [[ -f /root/veldmuis-debug-ssh-key ]]; then
  install -d -m 0700 -o live -g live /home/live/.ssh
  install -m 0600 -o live -g live /root/veldmuis-debug-ssh-key \
    /home/live/.ssh/authorized_keys
  install -d -m 0755 /etc/ssh/sshd_config.d
  cat >/etc/ssh/sshd_config.d/10-veldmuis-debug.conf <<'EOF'
AllowUsers live
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
  chmod 0644 /etc/ssh/sshd_config.d/10-veldmuis-debug.conf
  install -d -m 0755 /etc/veldmuis
  printf 'Debug build: sshd enabled for the live user.\n' >/etc/veldmuis/debug-build
  printf 'veldmuis-debug\n' >/etc/hostname
  rm -f /root/veldmuis-debug-ssh-key
fi

# The live session is an installer environment, so Skemer should not start on
# login. The package owns this autostart entry, so it cannot be replaced from
# the profile (mkarchiso copies airootfs before installing packages and refuses
# to overwrite package files).
rm -f /etc/xdg/autostart/skemer.desktop

enable_service_if_present plasmalogin.service
enable_service_if_present NetworkManager.service
enable_service_if_present power-profiles-daemon.service
enable_service_if_present pacman-init.service
if [[ -f /etc/veldmuis/debug-build ]]; then
  enable_service_if_present sshd.service
fi
systemctl set-default graphical.target
