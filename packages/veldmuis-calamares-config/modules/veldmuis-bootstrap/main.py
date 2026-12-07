#!/usr/bin/env python3
# SPDX-FileCopyrightText: no
# SPDX-License-Identifier: CC0-1.0
"""Run one Veldmuis bootstrap phase and report progress to Calamares.

Calamares only moves the progress bar when a job reports progress, and the
shellprocess module never does: the bar would sit on one percentage for the
whole 1.6 GiB base-system download and then jump. This job runs the same
bootstrap script, and while it runs it samples two cheap counters in the
target root:

  - bytes present in the target package cache, for the packages in this
    phase's plan (written by the script's prepare phase)
  - installed bytes, from the "installed" lines in the target pacman log

The bar therefore tracks downloaded and installed bytes directly, on any
connection speed, instead of moving at job boundaries only.
"""

import os
import re
import subprocess
import time

import libcalamares

BOOTSTRAP = "/usr/lib/veldmuis/veldmuis-calamares-bootstrap.sh"
STATE_DIR = "/tmp/veldmuis-calamares"
LOG_FILE = "/tmp/veldmuis-calamares-bootstrap.log"
DEFAULT_TIMEOUT = 7200

# Extraction runs roughly 20 times faster per byte than a network download, so
# one installed byte counts less than one downloaded byte towards the total.
INSTALL_WEIGHT = 0.05

CACHE_SUFFIXES = (
    ".pkg.tar.zst",
    ".pkg.tar.xz",
    ".pkg.tar.lz4",
    ".pkg.tar.gz",
    ".pkg.tar.bz2",
)

INSTALLED_RE = re.compile(r"\[ALPM\] installed (\S+) \(")


def pretty_name():
    """Job label shown in the installer."""
    return libcalamares.job.configuration.get("title", "Installing Veldmuis")


def read_plan(phase):
    """Return {package name: (download bytes, installed bytes)} for a phase."""
    plan = {}
    path = os.path.join(STATE_DIR, "plan-{!s}.tsv".format(phase))
    try:
        with open(path, encoding="utf-8") as plan_file:
            for line in plan_file:
                fields = line.rstrip("\n").split("\t")
                if len(fields) != 3:
                    continue
                try:
                    plan[fields[0]] = (int(fields[1]), int(fields[2]))
                except ValueError:
                    continue
    except OSError:
        libcalamares.utils.warning("Progress plan is missing: {!s}".format(path))
    return plan


def make_package_matcher(plan):
    """Return a function mapping a cache file stem to a planned package name.

    Cache files are named "<name>-<version>-<release>-<arch>.pkg.tar.zst", and
    package names may themselves contain dashes, so match the longest planned
    name that is a dash-delimited prefix of the stem.
    """
    names = set(plan)

    def match(stem):
        parts = stem.split("-")
        for index in range(len(parts) - 1, 0, -1):
            candidate = "-".join(parts[:index])
            if candidate in names:
                return candidate
        return None

    return match


def cache_stem(file_name):
    """Strip the .part marker and package archive suffix from a cache file."""
    if file_name.endswith(".part"):
        file_name = file_name[: -len(".part")]
    for suffix in CACHE_SUFFIXES:
        if file_name.endswith(suffix):
            return file_name[: -len(suffix)]
    return None


def downloaded_bytes(root, match):
    cache_dir = os.path.join(root, "var/cache/pacman/pkg")
    total = 0
    try:
        entries = os.scandir(cache_dir)
    except OSError:
        return total
    with entries:
        for entry in entries:
            stem = cache_stem(entry.name)
            if stem is None or match(stem) is None:
                continue
            try:
                total += entry.stat().st_size
            except OSError:
                continue
    return total


def installed_bytes(root, plan, seen):
    total = sum(plan[name][1] for name in seen)
    log_path = os.path.join(root, "var/log/pacman.log")
    try:
        log_file = open(log_path, encoding="utf-8", errors="replace")
    except OSError:
        return total
    with log_file:
        for line in log_file:
            found = INSTALLED_RE.search(line)
            if not found:
                continue
            name = found.group(1)
            if name in seen or name not in plan:
                continue
            seen.add(name)
            total += plan[name][1]
    return total


def run():
    configuration = libcalamares.job.configuration
    phase = str(configuration.get("phase") or "all")
    root = libcalamares.globalstorage.value("rootMountPoint")
    graphics = libcalamares.globalstorage.value("packagechooser_graphics") or ""
    extras = libcalamares.globalstorage.value("packagechooser_extras") or ""
    timeout = int(configuration.get("timeout") or DEFAULT_TIMEOUT)

    if not root:
        return (
            "No installation target",
            "Calamares did not provide a root mount point for the Veldmuis bootstrap.",
        )

    # Resolve this phase against the target's current state first, so the byte
    # totals cover exactly what the phase will download.
    planning = subprocess.run(
        [BOOTSTRAP, "plan", root, graphics, extras, phase], close_fds=True
    )
    if planning.returncode != 0:
        return (
            "Could not plan the Veldmuis installation",
            "The installer could not resolve the package list for the {!s} phase.<br/>"
            "Installation log: {!s}".format(phase, LOG_FILE),
        )

    plan = read_plan(phase)
    match = make_package_matcher(plan)
    seen = set()
    download_total = sum(sizes[0] for sizes in plan.values())
    install_total = sum(sizes[1] for sizes in plan.values())
    denominator = download_total + INSTALL_WEIGHT * install_total
    libcalamares.utils.debug(
        "Bootstrap phase {!s}: {!s} packages, {:.1f} MiB to download".format(
            phase, len(plan), download_total / 1048576.0
        )
    )

    process = subprocess.Popen([BOOTSTRAP, phase, root, graphics, extras], close_fds=True)
    started = time.monotonic()
    reported = 0.0

    while process.poll() is None:
        if time.monotonic() - started > timeout:
            process.terminate()
            try:
                process.wait(timeout=30)
            except subprocess.TimeoutExpired:
                process.kill()
            return (
                "Installation timed out",
                "The Veldmuis bootstrap phase '{!s}' did not finish within {!s} seconds.".format(
                    phase, timeout
                ),
            )
        if denominator > 0:
            done = downloaded_bytes(root, match) + INSTALL_WEIGHT * installed_bytes(
                root, plan, seen
            )
            reported = max(reported, min(done / denominator, 0.999))
            libcalamares.job.setprogress(reported)
        time.sleep(1)

    if process.returncode != 0:
        return (
            "The Veldmuis installer failed",
            "Bootstrap phase '{!s}' finished with exit code {!s}.<br/>"
            "Installation log: {!s}".format(phase, process.returncode, LOG_FILE),
        )

    libcalamares.job.setprogress(1.0)
    return None
