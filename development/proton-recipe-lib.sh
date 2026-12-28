#!/usr/bin/env bash
# Shared helpers for the Proton Experimental recipe drift check and sync.

if [[ "${BASH_SOURCE[0]:-}" == "${0}" ]]; then
  printf '[proton-recipe-lib] ERROR: source this file, do not execute it\n' >&2
  exit 1
fi

proton_github_get() {
  local url="$1"
  local -a headers=(-H 'Accept: application/vnd.github+json')

  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  fi

  curl --fail --silent --show-error --location "${headers[@]}" "${url}"
}

proton_latest_build() {
  local api_root="$1"
  local branch="$2"
  local json

  json="$(proton_github_get "${api_root%/}/repos/ValveSoftware/Proton/commits/${branch}")" \
    || return 1

  printf '%s' "${json}" | python3 -c '
import json
import re
import sys

data = json.load(sys.stdin)
message = data["commit"]["message"].splitlines()[0]
match = re.match(
    r"^experimental-bleeding-edge-([0-9]+\.[0-9]+)-([0-9]+)-([0-9]{8})-p[0-9a-f]+-w([0-9a-f]+)-",
    message,
)
if not match:
    raise SystemExit(f"unexpected Proton build message: {message}")
version, build_id, date, wine_short = match.groups()
print("proton_commit=" + data["sha"])
print("build_id=" + build_id)
print("version=" + version)
print("date=" + date)
print("wine_short=" + wine_short)
print(f"base_version=experimental-{version}-{date}-x86_64")
'
}

proton_resolve_wine_commit() {
  local api_root="$1"
  local short_ref="$2"
  local json

  json="$(proton_github_get "${api_root%/}/repos/ValveSoftware/wine/commits/${short_ref}")" \
    || return 1

  printf '%s' "${json}" | python3 -c '
import json
import re
import sys

sha = json.load(sys.stdin).get("sha", "")
if not re.fullmatch(r"[0-9a-f]{40}", sha):
    raise SystemExit(f"unexpected Wine commit response: {sha!r}")
print(sha)
'
}
