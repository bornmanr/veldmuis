#!/usr/bin/env python3
"""Install a Veldmuis ISO in QEMU and verify that the installed disk boots."""

import argparse
import base64
import os
import re
import select
import shutil
import subprocess
import sys
import time
from pathlib import Path

GUEST_INSTALL_SCRIPT = r"""set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin

DISK=/dev/vda
ROOT=/mnt

on_err() {
  local rc=$?
  echo "VELDMUIS_SMOKE_INSTALL_ERROR line=${1} rc=${rc}"
  exit "${rc}"
}
trap 'on_err "${LINENO}"' ERR

echo "VELDMUIS_SMOKE_STAGE partition"
wipefs -a "${DISK}" >/dev/null 2>&1 || true
parted -s -a optimal "${DISK}" \
  mklabel gpt \
  mkpart ESP fat32 1MiB 513MiB \
  set 1 esp on \
  mkpart root ext4 513MiB 100%
udevadm settle
mkfs.vfat -F32 -n VELDMUISESP "${DISK}1" >/dev/null
mkfs.ext4 -F -L veldmuis-root "${DISK}2" >/dev/null

mkdir -p "${ROOT}"
mount "${DISK}2" "${ROOT}"
mkdir -p "${ROOT}/boot"
mount -o defaults,fmask=0133,dmask=0022 "${DISK}1" "${ROOT}/boot"

if [[ -d /tmp/veldmuis-overlay ]]; then
  echo "VELDMUIS_SMOKE_STAGE overlay"
  install -Dm755 /tmp/veldmuis-overlay/veldmuis-calamares-bootstrap.sh \
    /usr/lib/veldmuis/veldmuis-calamares-bootstrap.sh
  install -Dm644 /tmp/veldmuis-overlay/installer-package-sets.sh \
    /usr/lib/veldmuis/installer-package-sets.sh
fi

echo "VELDMUIS_SMOKE_STAGE bootstrap"
/usr/lib/veldmuis/veldmuis-calamares-bootstrap.sh all "${ROOT}" all-open-source ""

if [[ -d /tmp/veldmuis-overlay ]]; then
  install -Dm755 /tmp/veldmuis-overlay/veldmuis-kernel-install-sync \
    "${ROOT}/usr/lib/veldmuis/veldmuis-kernel-install-sync"
fi

echo "VELDMUIS_SMOKE_STAGE post-install"
arch-chroot "${ROOT}" systemd-machine-id-setup
genfstab -U "${ROOT}" >"${ROOT}/etc/fstab"
arch-chroot "${ROOT}" mkinitcpio -P

ROOT_UUID="$(blkid -s UUID -o value "${DISK}2")"
[[ -n "${ROOT_UUID}" ]]
printf 'quiet root=UUID=%s rw\n' "${ROOT_UUID}" >"${ROOT}/etc/kernel/cmdline"

echo "VELDMUIS_SMOKE_STAGE bootloader"
bootctl --path="${ROOT}/boot" install
MACHINE_ID="$(tr -d '[:space:]' <"${ROOT}/etc/machine-id")"
[[ -n "${MACHINE_ID}" ]]
printf 'default %s*\ntimeout 3\nconsole-mode keep\n' "${MACHINE_ID}" \
  >"${ROOT}/boot/loader/loader.conf"

for kernel_path in "${ROOT}"/usr/lib/modules/*/vmlinuz; do
  [[ -f "${kernel_path}" ]] || continue
  kernel_version="$(basename "$(dirname "${kernel_path}")")"
  arch-chroot "${ROOT}" kernel-install add "${kernel_version}" \
    "/usr/lib/modules/${kernel_version}/vmlinuz"
done
arch-chroot "${ROOT}" /usr/lib/veldmuis/veldmuis-kernel-install-sync

echo "VELDMUIS_SMOKE_STAGE verify"
grep -qx 'ID=veldmuis' "${ROOT}/etc/os-release"
grep -qxF 'Include = /etc/pacman.conf.d/veldmuis.conf' "${ROOT}/etc/pacman.conf"
[[ -f "${ROOT}/boot/loader/entries/veldmuis-linux.conf" ]]
grep -q "options.*root=UUID=${ROOT_UUID}" "${ROOT}/boot/loader/entries/veldmuis-linux.conf"
arch-chroot "${ROOT}" pacman -Q veldmuis-desktop

echo "VELDMUIS_ARTIFACT_BEGIN install-bootctl-status.txt"
bootctl --path="${ROOT}/boot" status --no-pager || true
echo "VELDMUIS_ARTIFACT_END install-bootctl-status.txt"

echo "VELDMUIS_ARTIFACT_BEGIN install-checks.txt"
printf 'root_uuid=%s\n' "${ROOT_UUID}"
printf 'machine_id=%s\n' "${MACHINE_ID}"
ls -1 "${ROOT}/boot/loader/entries"
cat "${ROOT}/boot/loader/entries/veldmuis-linux.conf"
arch-chroot "${ROOT}" pacman -Q veldmuis-desktop
echo "VELDMUIS_ARTIFACT_END install-checks.txt"

echo 'root:veldmuis-smoke' | arch-chroot "${ROOT}" chpasswd

for entry in "${ROOT}"/boot/loader/entries/veldmuis-*.conf; do
  sed -i -E \
    's/^(options[[:space:]]+.*)$/\1 console=ttyS0 systemd.journald.forward_to_console=1 systemd.show_status=1 systemd.unit=multi-user.target/' \
    "${entry}"
done

sync
umount -R "${ROOT}"
echo "VELDMUIS_SMOKE_INSTALL_COMPLETE"
"""


class SmokeFailure(Exception):
    pass


class QemuSession:
    def __init__(self, command, log_path):
        self.log_path = Path(log_path)
        self.log_file = self.log_path.open("wb")
        self.buffer = b""
        self.process = subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            bufsize=0,
        )

    def close(self):
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=15)
        self.log_file.close()

    def _read(self, timeout):
        ready, _, _ = select.select([self.process.stdout], [], [], timeout)
        if not ready:
            return b""
        data = os.read(self.process.stdout.fileno(), 65536)
        if data:
            self.log_file.write(data)
            self.log_file.flush()
            self.buffer += data
        return data

    def wait_for(self, pattern, timeout, description):
        if isinstance(pattern, (str, bytes)):
            pattern = [pattern]
        patterns = [
            item.encode() if isinstance(item, str) else item for item in pattern
        ]
        combined = b"|".join(b"(?:" + item + b")" for item in patterns)
        regex = re.compile(combined)
        deadline = time.monotonic() + timeout

        while True:
            match = regex.search(self.buffer)
            if match:
                self.buffer = self.buffer[match.end() :]
                return match.group(0)
            if self.process.poll() is not None:
                self._read(0)
                match = regex.search(self.buffer)
                if match:
                    self.buffer = self.buffer[match.end() :]
                    return match.group(0)
                raise SmokeFailure(
                    "QEMU exited while waiting for {} (log: {})".format(
                        description, self.log_path
                    )
                )
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise SmokeFailure(
                    "Timed out waiting for {} after {}s (log: {})".format(
                        description, timeout, self.log_path
                    )
                )
            self._read(min(1.0, remaining))

    def send(self, data):
        if isinstance(data, str):
            data = data.encode()
        self.process.stdin.write(data)
        self.process.stdin.flush()

    def wait_for_exit(self, timeout):
        deadline = time.monotonic() + timeout
        while self.process.poll() is None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return False
            self._read(min(0.5, remaining))
        while self._read(0):
            pass
        return True

    def login(self, username, password, timeout, prompt_pattern):
        self.wait_for(rb"login: ", timeout, "login prompt")
        self.send(username + "\r")
        found = self.wait_for(
            [rb"Password:", prompt_pattern], 60, "login response"
        )
        if found == b"Password:":
            self.send(password + "\r")
            self.wait_for(prompt_pattern, 60, "shell prompt")

    def prepare_shell(self):
        self.send("stty -echo\r")
        self.wait_for(rb"[$#] $", 30, "shell prompt after disabling echo")
        self.send("PS1='VELDMUIS> '\r")
        self.wait_for(rb"VELDMUIS> ", 30, "test shell prompt")

    def run_shell(self, command, timeout, description):
        self.send(command + "\r")
        self.wait_for(rb"VELDMUIS> ", timeout, description)


def require_command(name):
    path = shutil.which(name)
    if not path:
        raise SmokeFailure("Missing required command: {}".format(name))
    return path


def find_ovmf():
    code_candidates = [
        os.environ.get("OVMF_CODE", ""),
        "/usr/share/OVMF/OVMF_CODE_4M.fd",
        "/usr/share/OVMF/OVMF_CODE.fd",
        "/usr/share/edk2/x64/OVMF_CODE.4m.fd",
        "/usr/share/edk2-ovmf/x64/OVMF_CODE.fd",
    ]
    vars_candidates = [
        os.environ.get("OVMF_VARS", ""),
        "/usr/share/OVMF/OVMF_VARS_4M.fd",
        "/usr/share/OVMF/OVMF_VARS.fd",
        "/usr/share/edk2/x64/OVMF_VARS.4m.fd",
        "/usr/share/edk2-ovmf/x64/OVMF_VARS.fd",
    ]
    code = next((Path(item) for item in code_candidates if item and Path(item).is_file()), None)
    vars_file = next(
        (Path(item) for item in vars_candidates if item and Path(item).is_file()), None
    )
    if not code or not vars_file:
        raise SmokeFailure("OVMF firmware was not found; set OVMF_CODE and OVMF_VARS")
    return code, vars_file


def select_accel(requested):
    if requested == "kvm":
        return "kvm"
    if requested == "tcg":
        return "tcg"
    if os.access("/dev/kvm", os.R_OK | os.W_OK):
        return "kvm"
    return "tcg"


def qemu_base_command(accel):
    args = [
        require_command("qemu-system-x86_64"),
        "-machine",
        "q35",
        "-accel",
        "kvm" if accel == "kvm" else "tcg,thread=multi",
        "-cpu",
        "host" if accel == "kvm" else "max",
        "-display",
        "none",
        "-monitor",
        "none",
        "-nic",
        "none",
        "-serial",
        "stdio",
    ]
    return args


def extract_iso_boot_files(iso_path, work_dir):
    bsdtar = require_command("bsdtar")
    blkid = require_command("blkid")
    listing = subprocess.run(
        [bsdtar, "-tf", str(iso_path)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.splitlines()
    kernel_entries = [
        item for item in listing if re.search(r"/boot/x86_64/vmlinuz-[^/]+$", item)
    ]
    initrd_entries = [
        item
        for item in listing
        if re.search(r"/boot/x86_64/initramfs-[^/]+\.img$", item)
    ]
    if not kernel_entries or not initrd_entries:
        raise SmokeFailure("Could not find the live kernel and initramfs in {}".format(iso_path))
    kernel_entry = kernel_entries[0]
    initrd_entry = initrd_entries[0]
    install_dir = kernel_entry.split("/boot/", 1)[0]
    if not install_dir:
        raise SmokeFailure("Could not determine the archiso install directory")

    extract_dir = work_dir / "iso"
    extract_dir.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [bsdtar, "-xf", str(iso_path), "-C", str(extract_dir), kernel_entry, initrd_entry],
        check=True,
    )
    iso_uuid = subprocess.run(
        [blkid, "-s", "UUID", "-o", "value", str(iso_path)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    if not iso_uuid:
        raise SmokeFailure("Could not read the ISO filesystem UUID")
    return (
        extract_dir / kernel_entry,
        extract_dir / initrd_entry,
        install_dir,
        iso_uuid,
    )


def pflash_args(ovmf_code, ovmf_vars):
    return [
        "-drive",
        "if=pflash,format=raw,readonly=on,file={}".format(ovmf_code),
        "-drive",
        "if=pflash,format=raw,file={}".format(ovmf_vars),
    ]


def disk_args(disk_path):
    return [
        "-drive",
        "file={},if=virtio,format=qcow2,cache=writeback".format(disk_path),
    ]


def upload_base64_file(session, content, remote_path, description):
    encoded = base64.b64encode(content).decode()
    chunks = [encoded[index : index + 512] for index in range(0, len(encoded), 512)]
    encoded_path = remote_path + ".b64"
    session.run_shell(
        "rm -f '{}'".format(encoded_path), 30, "clear {}".format(description)
    )
    for chunk in chunks:
        session.run_shell(
            "printf '%s' '{}' >> '{}'".format(chunk, encoded_path),
            30,
            "upload {} chunk".format(description),
        )
    session.run_shell(
        "base64 -d '{}' > '{}'".format(encoded_path, remote_path),
        30,
        "decode {}".format(description),
    )


def upload_installer_tree(session, installer_tree):
    overlay_dir = installer_tree.resolve()
    files = (
        (
            "packages/veldmuis-calamares-config/veldmuis-calamares-bootstrap.sh",
            "veldmuis-calamares-bootstrap.sh",
        ),
        (
            "packages/veldmuis-calamares-config/installer-package-sets.sh",
            "installer-package-sets.sh",
        ),
        (
            "packages/veldmuis-boot/veldmuis-kernel-install-sync",
            "veldmuis-kernel-install-sync",
        ),
    )
    session.run_shell(
        "rm -rf /tmp/veldmuis-overlay && mkdir -p /tmp/veldmuis-overlay",
        30,
        "prepare overlay directory",
    )
    for relative_path, remote_name in files:
        source_path = overlay_dir / relative_path
        if not source_path.is_file():
            raise SmokeFailure("Installer source file not found: {}".format(source_path))
        upload_base64_file(
            session,
            source_path.read_bytes(),
            "/tmp/veldmuis-overlay/{}".format(remote_name),
            remote_name,
        )


def upload_and_run_guest_script(session):
    upload_base64_file(
        session,
        GUEST_INSTALL_SCRIPT.encode(),
        "/tmp/veldmuis-smoke.sh",
        "install script",
    )
    session.send(
        "sudo bash /tmp/veldmuis-smoke.sh; rc=$?; "
        "if [ $rc -eq 0 ]; then echo VELDMUIS_SMOKE_INSTALL_OK; "
        "else echo VELDMUIS_SMOKE_INSTALL_FAILED:$rc; fi\r"
    )
    match = session.wait_for(
        [rb"VELDMUIS_SMOKE_INSTALL_OK", rb"VELDMUIS_SMOKE_INSTALL_FAILED:[0-9]+"],
        INSTALL_TIMEOUT,
        "installer result",
    )
    if match != b"VELDMUIS_SMOKE_INSTALL_OK":
        raise SmokeFailure(
            "Guest installation failed: {} (log: {})".format(
                match.decode(errors="replace"), session.log_path
            )
        )


def extract_artifacts(log_path, work_dir):
    if not log_path.is_file():
        return
    text = log_path.read_bytes().decode("utf-8", errors="replace")
    regex = re.compile(
        r"VELDMUIS_ARTIFACT_BEGIN ([^\r\n]+)\r?\n(.*?)VELDMUIS_ARTIFACT_END \1",
        re.DOTALL,
    )
    for name, content in regex.findall(text):
        safe_name = Path(name).name
        if not safe_name:
            continue
        cleaned = content.replace("\r\n", "\n")
        cleaned = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", cleaned)
        (work_dir / safe_name).write_text(cleaned, encoding="utf-8")


def stop_qemu(session):
    try:
        session.send("poweroff -f\r")
    except (BrokenPipeError, OSError):
        pass
    if not session.wait_for_exit(60):
        session.close()


def run_install(args, work_dir, iso_path, ovmf_code, ovmf_vars, accel, installer_tree=None):
    install_serial = work_dir / "install-serial.log"
    kernel_path, initrd_path, install_dir, iso_uuid = extract_iso_boot_files(
        iso_path, work_dir
    )
    disk_path = work_dir / "target.qcow2"
    subprocess.run(
        [require_command("qemu-img"), "create", "-f", "qcow2", str(disk_path), "24G"],
        check=True,
        stdout=subprocess.DEVNULL,
    )

    cmdline = (
        "archisobasedir={} archisosearchuuid={} cow_spacesize=4G "
        "console=ttyS0 systemd.unit=multi-user.target "
        "systemd.journald.forward_to_console=1"
    ).format(install_dir, iso_uuid)
    command = (
        qemu_base_command(accel)
        + ["-m", str(args.memory_mb), "-smp", str(args.cpus)]
        + pflash_args(ovmf_code, ovmf_vars)
        + disk_args(disk_path)
        + [
            "-drive",
            "file={},media=cdrom,readonly=on,format=raw".format(iso_path),
            "-kernel",
            str(kernel_path),
            "-initrd",
            str(initrd_path),
            "-append",
            cmdline,
            "-no-reboot",
        ]
    )

    session = QemuSession(command, install_serial)
    try:
        prompt = rb"\[live@[^\r\n]*\][^\r\n]*[$#] "
        session.login("live", "", args.bootstrap_timeout, prompt)
        session.prepare_shell()
        if installer_tree is not None:
            upload_installer_tree(session, installer_tree)
        upload_and_run_guest_script(session)
        stop_qemu(session)
    finally:
        session.close()
        extract_artifacts(install_serial, work_dir)


def run_boot(args, work_dir, ovmf_code, ovmf_vars, accel):
    boot_serial = work_dir / "boot-serial.log"
    disk_path = work_dir / "target.qcow2"
    command = (
        qemu_base_command(accel)
        + ["-m", str(args.memory_mb), "-smp", str(args.cpus), "-no-reboot"]
        + pflash_args(ovmf_code, ovmf_vars)
        + disk_args(disk_path)
    )
    session = QemuSession(command, boot_serial)
    try:
        prompt = rb"\[root@[^\r\n]*\][^\r\n]*# "
        session.login("root", "veldmuis-smoke", args.boot_timeout, prompt)
        session.prepare_shell()

        session.send(
            'state="$(systemctl is-system-running --wait || true)"; '
            'echo "VELDMUIS_SMOKE_BOOT_STATE:${state}:"\r'
        )
        match = session.wait_for(
            rb"VELDMUIS_SMOKE_BOOT_STATE:[A-Za-z-]+:", 120, "system state"
        )
        state = match.decode().split(":", 1)[1].rstrip(":")
        if state not in ("running", "degraded"):
            raise SmokeFailure(
                "Installed system state is {!r} (log: {})".format(state, boot_serial)
            )

        session.run_shell(
            'echo "VELDMUIS_ARTIFACT_BEGIN boot-bootctl-status.txt"; '
            "bootctl status --no-pager || true; "
            'echo "VELDMUIS_ARTIFACT_END boot-bootctl-status.txt"',
            60,
            "bootctl status",
        )
        session.run_shell(
            'echo "VELDMUIS_ARTIFACT_BEGIN boot-failed-units.txt"; '
            "systemctl --failed --no-pager; "
            'echo "VELDMUIS_ARTIFACT_END boot-failed-units.txt"',
            60,
            "failed units",
        )
        session.run_shell(
            'echo "VELDMUIS_ARTIFACT_BEGIN boot-checks.txt"; '
            'grep "^ID=" /etc/os-release; '
            "pacman -Q veldmuis-desktop; "
            "ls -1 /boot/loader/entries; "
            'echo "VELDMUIS_ARTIFACT_END boot-checks.txt"',
            60,
            "installed checks",
        )

        session.send(
            "if grep -qx 'ID=veldmuis' /etc/os-release && "
            "pacman -Q veldmuis-desktop >/dev/null 2>&1 && "
            "[ -f /boot/loader/entries/veldmuis-linux.conf ] && "
            "[ -z \"$(systemctl --failed --no-legend 2>/dev/null)\" ]; then "
            "echo VELDMUIS_SMOKE_BOOT_OK; else echo VELDMUIS_SMOKE_BOOT_FAILED; fi\r"
        )
        match = session.wait_for(
            [rb"VELDMUIS_SMOKE_BOOT_OK", rb"VELDMUIS_SMOKE_BOOT_FAILED"],
            60,
            "boot checks",
        )
        if match != b"VELDMUIS_SMOKE_BOOT_OK":
            raise SmokeFailure(
                "Installed system check failed (log: {})".format(boot_serial)
            )

        session.run_shell(
            'echo "VELDMUIS_ARTIFACT_BEGIN boot-journalctl.log"; '
            "journalctl -b --no-pager; "
            'echo "VELDMUIS_ARTIFACT_END boot-journalctl.log"',
            180,
            "journalctl",
        )
        session.send("echo VELDMUIS_SMOKE_BOOT_COMPLETE\r")
        session.wait_for(b"VELDMUIS_SMOKE_BOOT_COMPLETE", 30, "boot completion")
        stop_qemu(session)
        print("[iso-smoke-test] installed system state: {}".format(state))
    finally:
        session.close()
        extract_artifacts(boot_serial, work_dir)


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iso", required=True, type=Path, help="Veldmuis installer ISO")
    parser.add_argument(
        "--work-dir",
        type=Path,
        default=Path(os.environ.get("RUNNER_TEMP", "/tmp")) / "veldmuis-iso-smoke",
        help="Directory for logs and disk image",
    )
    parser.add_argument(
        "--installer-tree",
        type=Path,
        help="Overlay installer bootstrap and boot-sync scripts from this checkout",
    )
    parser.add_argument("--accel", choices=("auto", "kvm", "tcg"), default="auto")
    parser.add_argument("--memory-mb", type=int, default=4096)
    parser.add_argument("--cpus", type=int, default=4)
    parser.add_argument("--bootstrap-timeout", type=int, default=900)
    parser.add_argument("--boot-timeout", type=int, default=900)
    return parser.parse_args(argv)


INSTALL_TIMEOUT = 7200


def main(argv):
    global INSTALL_TIMEOUT
    args = parse_args(argv)
    args.iso = args.iso.resolve()
    if not args.iso.is_file():
        print("ISO not found: {}".format(args.iso), file=sys.stderr)
        return 1
    args.work_dir = args.work_dir.resolve()
    args.work_dir.mkdir(parents=True, exist_ok=True)
    INSTALL_TIMEOUT = args.bootstrap_timeout
    ovmf_code, ovmf_vars_template = find_ovmf()
    ovmf_vars = args.work_dir / "ovmf-vars.fd"
    shutil.copyfile(ovmf_vars_template, ovmf_vars)
    accel = select_accel(args.accel)
    print("[iso-smoke-test] ISO: {}".format(args.iso))
    print("[iso-smoke-test] work dir: {}".format(args.work_dir))
    print("[iso-smoke-test] accelerator: {}".format(accel))
    installer_tree = args.installer_tree.resolve() if args.installer_tree else None
    try:
        run_install(
            args,
            args.work_dir,
            args.iso,
            ovmf_code,
            ovmf_vars,
            accel,
            installer_tree=installer_tree,
        )
        run_boot(args, args.work_dir, ovmf_code, ovmf_vars, accel)
    except SmokeFailure as exc:
        print("[iso-smoke-test] ERROR: {}".format(exc), file=sys.stderr)
        return 1
    print("[iso-smoke-test] installer smoke test passed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
