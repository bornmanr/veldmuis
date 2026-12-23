#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

fail() {
  printf '[check-package-mutations] ERROR: %s\n' "$*" >&2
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

python3 - <<'PY'
import json
from pathlib import Path
policy = json.loads(Path("packages/veldmuis-sync/firefox-policies.json").read_text())
bookmarks = policy["policies"]["Bookmarks"]
if len(bookmarks) != 1:
    raise SystemExit("expected one bookmark policy")
entry = bookmarks[0]
if entry.get("Title") != "Syncthing" or entry.get("URL") != "http://127.0.0.1:8384/":
    raise SystemExit("unexpected Syncthing bookmark policy")
if entry.get("Folder") != "Veldmuis" or entry.get("Placement") != "menu":
    raise SystemExit("unexpected bookmark folder or placement")
PY

require_text packages/veldmuis-sync/PKGBUILD "etc/firefox/policies/policies.json"
require_text packages/veldmuis-sync/PKGBUILD "backup=('etc/firefox/policies/policies.json')"
forbid_text packages/veldmuis-sync/PKGBUILD "distribution.ini"
forbid_text packages/veldmuis-sync/veldmuis-syncthing-setup "syncthing.localhost"
forbid_text packages/veldmuis-sync/veldmuis-syncthing-setup "/etc/hosts"
require_text packages/veldmuis-sync/veldmuis-syncthing-setup "http://127.0.0.1:8384/"
forbid_text packages/veldmuis-sync/veldmuis-sync.install "sed -i"
forbid_text packages/veldmuis-sync/veldmuis-sync.install "install_firefox_bookmark"
forbid_text packages/veldmuis-sync/veldmuis-sync.install "ensure_hosts_alias"

test_root="$(mktemp -d)"
render_root="$(mktemp -d)"
trap 'rm -rf "${test_root}" "${render_root}"' EXIT
mkdir -p "${test_root}/etc" "${test_root}/usr/lib/firefox/distribution"
cat >"${test_root}/etc/hosts" <<'EOF'
127.0.0.1 localhost
::1 localhost

127.0.0.1 syncthing.localhost
EOF
cat >"${test_root}/etc/hosts.expected" <<'EOF'
127.0.0.1 localhost
::1 localhost
EOF
cat >"${test_root}/usr/lib/firefox/distribution/distribution.ini" <<'EOF'
[Global]
bookmarks.initialized.pref=distribution.veldmuis.bookmarksProcessed
id=archlinux
version=1.0
about=Mozilla Firefox for Arch Linux

[Preferences]
app.distributor=archlinux
app.distributor.channel=firefox
app.partner.archlinux=archlinux

# Veldmuis one-time Firefox bookmark
[BookmarksMenu]
item.1.type=folder
item.1.title=Veldmuis
item.1.folderId=veldmuis-sync

[BookmarksFolder-veldmuis-sync]
item.1.type=bookmark
item.1.title=Syncthing
item.1.link=http://syncthing.localhost:8384/
EOF
cat >"${test_root}/usr/lib/firefox/distribution/distribution.expected" <<'EOF'
[Global]
id=archlinux
version=1.0
about=Mozilla Firefox for Arch Linux

[Preferences]
app.distributor=archlinux
app.distributor.channel=firefox
app.partner.archlinux=archlinux
EOF
VELDMUIS_SYNC_ROOT="${test_root}" bash -c '
  . packages/veldmuis-sync/veldmuis-sync.install
  post_install
  post_upgrade
  post_remove
'
cmp -s "${test_root}/etc/hosts" "${test_root}/etc/hosts.expected" || fail "hosts cleanup did not restore /etc/hosts"
cmp -s "${test_root}/usr/lib/firefox/distribution/distribution.ini" "${test_root}/usr/lib/firefox/distribution/distribution.expected" || fail "Firefox cleanup did not restore distribution.ini"

require_text archiso/veldmuis/airootfs/usr/local/bin/veldmuis-calamares-root-runner "/run/veldmuis/calamares/modules/graphics.conf"
require_text archiso/veldmuis/airootfs/usr/local/bin/veldmuis-calamares-root-runner 'XDG_CONFIG_DIRS="/run/veldmuis:'
require_text archiso/veldmuis/airootfs/usr/local/bin/veldmuis-calamares-root-runner "exec /usr/bin/calamares -X -d"
forbid_text archiso/veldmuis/airootfs/usr/local/bin/veldmuis-calamares-root-runner "/etc/calamares/modules/graphics.conf"

VELDMUIS_CALAMARES_SKIP_EXEC=1 \
VELDMUIS_CALAMARES_SKIP_PREFLIGHT=1 \
VELDMUIS_CALAMARES_GRAPHICS_CONF_PATH="${render_root}/graphics.conf" \
VELDMUIS_CALAMARES_GRAPHICS_TEMPLATE_PATH="${repo_root}/packages/veldmuis-calamares-config/modules/graphics.conf" \
VELDMUIS_CALAMARES_LOG_PATH="${render_root}/calamares.log" \
VELDMUIS_CALAMARES_BOOTSTRAP_LOG_PATH="${render_root}/bootstrap.log" \
  bash archiso/veldmuis/airootfs/usr/local/bin/veldmuis-calamares-root-runner
require_text "${render_root}/graphics.conf" "mode: required"
require_text "${render_root}/graphics.conf" "id: all-open-source"

require_text packages/veldmuis-displaymanager/PKGBUILD "/usr/lib/plasmalogin/defaults.conf"
require_text docs/packages.md "/usr/lib/plasmalogin/defaults.conf"
require_text docs/packages.md "/etc/plasmalogin.conf"

printf '[check-package-mutations] sync policy, legacy cleanup, graphics rendering, and greeter config verified\n'
