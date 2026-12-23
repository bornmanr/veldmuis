#!/usr/bin/env python3
"""Download and verify the installer ISO named by the published network channel."""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

DEFAULT_CHANNEL_URL = "https://downloads.veldmuislinux.org/iso/channels/network.json"
USER_AGENT = "veldmuis-iso-fetch/1"


class FetchError(Exception):
    pass


def fetch_bytes(url):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def fetch_file(url, path):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=120) as response, path.open("wb") as output:
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            output.write(chunk)


def parse_manifest(text):
    fields = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        if key in fields:
            raise FetchError("Duplicate manifest field: {}".format(key))
        fields[key] = value
    return fields


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        while True:
            chunk = source.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def require_https(url, label):
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme != "https" or not parsed.netloc:
        raise FetchError("{} must use HTTPS: {}".format(label, url))


def verify_manifest_signature(manifest_path, signature_path, keyring_path):
    if not keyring_path.is_file():
        raise FetchError("Release keyring not found: {}".format(keyring_path))
    result = subprocess.run(
        ["gpgv", "--keyring", str(keyring_path), str(signature_path), str(manifest_path)],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise FetchError(
            "Manifest signature verification failed:\n{}".format(result.stderr.strip())
        )


def channel_manifest_url(channel_url):
    parsed = urllib.parse.urlparse(channel_url)
    if not parsed.path.endswith(".json"):
        raise FetchError("Channel URL must end with .json: {}".format(channel_url))
    manifest_path = parsed.path[:-5] + ".manifest.txt"
    return urllib.parse.urlunparse(parsed._replace(path=manifest_path))


def validate_channel_document(document, manifest):
    if document.get("schema_version") != 1:
        raise FetchError("Unsupported channel schema version")
    if document.get("installer") != "network":
        raise FetchError("Channel is not a network installer channel")

    iso = document.get("iso")
    if not isinstance(iso, dict):
        raise FetchError("Channel document has no ISO record")
    iso_name = iso.get("name", "")
    if not re.fullmatch(r"[A-Za-z0-9._+-]+\.iso", iso_name):
        raise FetchError("Unsafe ISO name in channel document: {}".format(iso_name))
    if document.get("release_tag") != manifest.get("release_tag"):
        raise FetchError("Channel release tag does not match the signed manifest")
    if iso_name != manifest.get("iso_name"):
        raise FetchError("Channel ISO name does not match the signed manifest")
    if iso.get("sha256") != manifest.get("sha256"):
        raise FetchError("Channel ISO checksum does not match the signed manifest")
    if iso.get("bytes") != int(manifest.get("iso_bytes", "-1")):
        raise FetchError("Channel ISO size does not match the signed manifest")
    if not re.fullmatch(r"[0-9a-f]{64}", iso.get("sha256", "")):
        raise FetchError("Channel ISO checksum is malformed")
    if iso.get("bytes", 0) <= 0:
        raise FetchError("Channel ISO size is invalid")

    iso_url = iso.get("url", "")
    checksum_url = iso.get("checksum_url", "")
    require_https(iso_url, "ISO URL")
    require_https(checksum_url, "checksum URL")
    if urllib.parse.urlparse(iso_url).path.rsplit("/", 1)[-1] != iso_name:
        raise FetchError("ISO URL does not end with the declared ISO name")
    return iso


def download_checksum(checksum_url, iso_name, expected_sha256):
    text = fetch_bytes(checksum_url).decode("utf-8", errors="replace")
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1].lstrip("*") == iso_name:
            if parts[0] != expected_sha256:
                raise FetchError("Published checksum file disagrees with the signed manifest")
            return text
    raise FetchError("Published checksum file does not list {}".format(iso_name))


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--channel-url", default=DEFAULT_CHANNEL_URL)
    parser.add_argument(
        "--output-dir",
        required=True,
        type=Path,
        help="Directory for the verified ISO and channel metadata",
    )
    parser.add_argument(
        "--keyring",
        type=Path,
        default=Path(__file__).resolve().parent.parent
        / "packages"
        / "veldmuis-keyring"
        / "veldmuis.gpg",
    )
    return parser.parse_args(argv)


def main(argv):
    args = parse_args(argv)
    channel_url = args.channel_url
    require_https(channel_url, "Channel URL")
    args.output_dir.mkdir(parents=True, exist_ok=True)

    try:
        document_text = fetch_bytes(channel_url)
        document = json.loads(document_text)
        manifest_url = channel_manifest_url(channel_url)
        require_https(manifest_url, "Manifest URL")

        manifest_path = args.output_dir / "network.manifest.txt"
        signature_path = args.output_dir / "network.manifest.txt.sig"
        fetch_file(manifest_url, manifest_path)
        fetch_file(manifest_url + ".sig", signature_path)
        verify_manifest_signature(manifest_path, signature_path, args.keyring)
        manifest = parse_manifest(manifest_path.read_text(encoding="utf-8"))
        iso = validate_channel_document(document, manifest)

        iso_name = iso["name"]
        iso_path = args.output_dir / iso_name
        expected_sha256 = iso["sha256"]
        expected_bytes = iso["bytes"]
        checksum_text = download_checksum(
            iso["checksum_url"], iso_name, expected_sha256
        )
        (args.output_dir / (iso_name + ".sha256")).write_text(
            checksum_text, encoding="utf-8"
        )
        (args.output_dir / "network.json").write_bytes(document_text)

        if iso_path.is_file():
            actual_bytes = iso_path.stat().st_size
            actual_sha256 = sha256_file(iso_path)
            if actual_bytes == expected_bytes and actual_sha256 == expected_sha256:
                print(
                    "[fetch-published-iso] reusing verified ISO: {}".format(iso_path),
                    file=sys.stderr,
                )
                print(iso_path)
                return 0
            print(
                "[fetch-published-iso] existing ISO does not match; downloading again",
                file=sys.stderr,
            )
            iso_path.unlink()

        partial_path = args.output_dir / (iso_name + ".part")
        print(
            "[fetch-published-iso] downloading {} ({} bytes)".format(
                iso_name, expected_bytes
            ),
            file=sys.stderr,
        )
        fetch_file(iso["url"], partial_path)
        actual_bytes = partial_path.stat().st_size
        if actual_bytes != expected_bytes:
            partial_path.unlink(missing_ok=True)
            raise FetchError(
                "ISO size mismatch: expected {}, got {}".format(
                    expected_bytes, actual_bytes
                )
            )
        actual_sha256 = sha256_file(partial_path)
        if actual_sha256 != expected_sha256:
            partial_path.unlink(missing_ok=True)
            raise FetchError(
                "ISO checksum mismatch: expected {}, got {}".format(
                    expected_sha256, actual_sha256
                )
            )
        partial_path.rename(iso_path)
        print(
            "[fetch-published-iso] verified release {} ISO: {}".format(
                manifest.get("release_tag"), iso_path
            ),
            file=sys.stderr,
        )
        print(iso_path)
        return 0
    except (FetchError, OSError, ValueError, json.JSONDecodeError) as exc:
        print("[fetch-published-iso] ERROR: {}".format(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
