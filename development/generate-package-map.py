#!/usr/bin/env python3

import json
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
OUTPUT_PATH = REPO_ROOT / "docs" / "package-map.json"


def run_bash(script: str) -> str:
    result = subprocess.run(
        ["bash", "-c", script],
        cwd=REPO_ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    return result.stdout


def read_manifest_packages():
    output = run_bash(
        """
        source development/package-manifest.sh
        for name in "${veldmuis_core_package_order[@]}"; do
          printf 'repo\\0veldmuis-core\\0'
          printf '%s\\0' "$name"
        done
        for name in "${veldmuis_extra_package_order[@]}"; do
          printf 'repo\\0veldmuis-extra\\0'
          printf '%s\\0' "$name"
        done
        """
    )
    values = [value for value in output.split("\0") if value != ""]
    packages = []
    index = 0
    while index < len(values):
        if values[index] != "repo":
            break
        packages.append((values[index + 1], values[index + 2]))
        index += 3
    return packages


def read_pkgbuild_metadata(pkgbuild_path: Path):
    script = r'''
source "$1"
printf 'pkgver\0%s\0' "${pkgver:-}"
printf 'pkgrel\0%s\0' "${pkgrel:-}"
printf 'pkgdesc\0%s\0' "${pkgdesc:-}"
for field in depends makedepends optdepends provides conflicts; do
  eval 'for value in "${'"$field"'[@]}"; do printf "%s\\0%s\\0" "$field" "$value"; done'
done
'''
    result = subprocess.run(
        ["bash", "-c", script, "_", str(pkgbuild_path)],
        cwd=REPO_ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    records = result.stdout.split("\0")
    metadata = {
        "version": "",
        "description": "",
        "depends": [],
        "makedepends": [],
        "optdepends": [],
        "provides": [],
        "conflicts": [],
    }
    index = 0
    while index + 1 < len(records):
        key = records[index]
        value = records[index + 1]
        if key == "":
            break
        if key == "pkgver":
            metadata["version"] = value
        elif key == "pkgrel":
            metadata["version"] = (
                f'{metadata["version"]}-{value}' if metadata["version"] else value
            )
        elif key == "pkgdesc":
            metadata["description"] = value
        else:
            metadata.setdefault(key, []).append(value)
        index += 2
    return metadata


def read_installer_arrays():
    output = run_bash(
        """
        source packages/veldmuis-calamares-config/installer-package-sets.sh
        for name in $(compgen -A variable | grep '^veldmuis_installer_.*_packages$' | sort); do
          eval 'for value in "${'"$name"'[@]}"; do printf "%s\\0%s\\0" "$name" "$value"; done'
        done
        """
    )
    arrays = {}
    records = [value for value in output.split("\0") if value != ""]
    for index in range(0, len(records) - 1, 2):
        arrays.setdefault(records[index], []).append(records[index + 1])
    return arrays


def read_function_body(source: str, function_name: str) -> str:
    match = re.search(
        rf"{re.escape(function_name)}\(\)\s*\{{(.*?)\n\}}", source, re.DOTALL
    )
    return match.group(1) if match else ""


def read_installer_metadata(arrays):
    bootstrap = (
        REPO_ROOT
        / "packages"
        / "veldmuis-calamares-config"
        / "veldmuis-calamares-bootstrap.sh"
    ).read_text()
    extras_function = read_function_body(bootstrap, "selected_extras_packages")
    extras_mapping = {}
    for match in re.finditer(
        r"extras_has\s+(\S+);\s+then\s+printf\s+'%s\\n'\s+\"\$\{(\w+)\[@\]\}\"",
        extras_function,
        re.DOTALL,
    ):
        extras_mapping[match.group(1)] = arrays.get(match.group(2), [])

    graphics_function = read_function_body(bootstrap, "selected_graphics_packages")
    graphics_mapping = {}
    for match in re.finditer(
        r"([a-z0-9-]+)\)\s+printf\s+'%s\\n'\s+\"\$\{(\w+)\[@\]\}\"",
        graphics_function,
    ):
        graphics_mapping[match.group(1)] = arrays.get(match.group(2), [])

    cpu_mapping = {}
    for name, values in arrays.items():
        match = re.match(r"^veldmuis_installer_cpu_(\w+)_packages$", name)
        if match:
            cpu_mapping[match.group(1)] = values

    extras_qml = (
        REPO_ROOT
        / "packages"
        / "veldmuis-calamares-config"
        / "branding"
        / "veldmuis"
        / "extras.qml"
    ).read_text()
    extras_labels = {}
    for match in re.finditer(
        r'OptionRow\s*\{\s*id:\s*(\w+)\s*title:\s*qsTr\("([^"]*)"\)\s*description:\s*qsTr\("([^"]*)"\)',
        extras_qml,
        re.DOTALL,
    ):
        option_id = re.sub(r"([a-z0-9])([A-Z])", r"\1-\2", match.group(1)).lower()
        extras_labels[option_id] = {
            "title": match.group(2),
            "description": match.group(3),
        }

    extras = {}
    for option_id, label in extras_labels.items():
        if option_id in extras_mapping:
            extras[option_id] = {
                "packages": extras_mapping[option_id],
                "title": label["title"],
                "description": label["description"],
            }
    for token, packages in extras_mapping.items():
        if token not in extras:
            extras[token] = {
                "packages": packages,
                "title": token,
                "description": "",
            }

    graphics_conf = (
        REPO_ROOT
        / "packages"
        / "veldmuis-calamares-config"
        / "modules"
        / "graphics.conf"
    ).read_text()
    graphics_meta = {}
    current_id = None
    for line in graphics_conf.splitlines():
        id_match = re.match(r"^\s*-\s*id:\s*(\S+)\s*$", line)
        if id_match:
            current_id = id_match.group(1)
            continue
        if current_id is None:
            continue
        name_match = re.match(r'^\s*name:\s*"(.*)"\s*$', line)
        if name_match:
            graphics_meta.setdefault(current_id, {})["title"] = name_match.group(1)
            continue
        description_match = re.match(r'^\s*description:\s*"(.*)"\s*$', line)
        if description_match:
            graphics_meta.setdefault(current_id, {})["description"] = (
                description_match.group(1)
            )

    graphics = {}
    for choice, packages in graphics_mapping.items():
        graphics[choice] = {
            "packages": packages,
            "title": graphics_meta.get(choice, {}).get("title", choice),
            "description": graphics_meta.get(choice, {}).get("description", ""),
        }

    return {
        "base": arrays.get("veldmuis_installer_base_packages", []),
        "cpu": cpu_mapping,
        "graphics": graphics,
        "extras": extras,
    }


def read_nvidia_packages():
    output = run_bash(
        """
        source packages/veldmuis-nvidia-legacy/nvidia-580xx-package-set.sh
        for name in "${veldmuis_nvidia_580xx_repository_packages[@]}"; do
          printf '%s\\0' "$name"
        done
        """
    )
    return [value for value in output.split("\0") if value != ""]


def read_package_file(path: Path):
    values = []
    for line in path.read_text().splitlines():
        value = line.split("#", 1)[0].strip()
        if value:
            values.append(value)
    return values


def build_data():
    manifest_packages = read_manifest_packages()
    repositories = {
        "veldmuis-core": [],
        "veldmuis-extra": [],
    }
    packages = {}
    for repo, package_name in manifest_packages:
        repositories[repo].append(package_name)
        pkgbuild = REPO_ROOT / "packages" / package_name / "PKGBUILD"
        if not pkgbuild.exists():
            raise SystemExit(f"Missing PKGBUILD for manifest package: {package_name}")
        metadata = read_pkgbuild_metadata(pkgbuild)
        metadata["repository"] = repo
        packages[package_name] = metadata
    arrays = read_installer_arrays()
    return {
        "schema_version": 1,
        "repositories": repositories,
        "packages": packages,
        "nvidia_repository_packages": read_nvidia_packages(),
        "installer": read_installer_metadata(arrays),
        "live": {
            "bootstrap": read_package_file(
                REPO_ROOT / "archiso" / "veldmuis" / "bootstrap_packages.x86_64"
            ),
            "packages": read_package_file(
                REPO_ROOT / "archiso" / "veldmuis" / "packages.x86_64"
            ),
        },
    }


def main():
    data = build_data()
    rendered = json.dumps(data, indent=2) + "\n"
    if len(sys.argv) > 1 and sys.argv[1] == "--check":
        current = OUTPUT_PATH.read_text() if OUTPUT_PATH.exists() else ""
        if current != rendered:
            print(
                f"{OUTPUT_PATH.relative_to(REPO_ROOT)} is out of date; run development/generate-package-map.py",
                file=sys.stderr,
            )
            return 1
        return 0
    OUTPUT_PATH.write_text(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
