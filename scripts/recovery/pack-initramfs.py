#!/usr/bin/env python3
import gzip
import re
import sys
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT.parents[1]
ASSETS = PROJECT / ".work/recovery-initramfs"
DEBIAN = PROJECT / ".work/recovery-debian/extracted/install.amd/initrd.gz"
PHONE_COMPANION_FILES = (
    "desktop/phone-companion/AppScope/app.json5",
    "desktop/phone-companion/AppScope/resources/base/element/string.json",
    "desktop/phone-companion/AppScope/resources/base/media/icon.png",
    "desktop/phone-companion/build-profile.json5",
    "desktop/phone-companion/hvigorfile.js",
    "desktop/phone-companion/hvigorw",
    "desktop/phone-companion/hvigor/hvigor-config.json5",
    "desktop/phone-companion/hvigor/hvigor-wrapper.js",
    "desktop/phone-companion/oh-package.json5",
    "desktop/phone-companion/phone_companion/oh-package.json5",
    "desktop/phone-companion/phone_companion/build-profile.json5",
    "desktop/phone-companion/phone_companion/hvigorfile.js",
    "desktop/phone-companion/phone_companion/src/main/module.json5",
    "desktop/phone-companion/phone_companion/src/main/ets/entryability/EntryAbility.ets",
    "desktop/phone-companion/phone_companion/src/main/ets/pages/Index.ets",
    "desktop/phone-companion/phone_companion/src/main/ets/services/CrossDeviceProtocol.ts",
    "desktop/phone-companion/phone_companion/src/main/ets/services/PhoneLinkService.ts",
    "desktop/phone-companion/phone_companion/src/main/resources/base/element/string.json",
    "desktop/phone-companion/phone_companion/src/main/resources/base/element/color.json",
    "desktop/phone-companion/phone_companion/src/main/resources/base/media/icon.png",
    "desktop/phone-companion/phone_companion/src/main/resources/base/profile/main_pages.json",
    "scripts/build-phone-companion.sh",
    "tests/wireless_protocol_test.mjs",
    "tests/phone_link_service_test.mjs",
    "tests/cross_device_service_test.mjs",
)

PAYLOAD_FILES = (
    "desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets",
    "desktop/standalone-launcher/pad_launcher/src/main/ets/services/WorkspaceContextService.ts",
    "desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceProtocol.ts",
    "desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceService.ts",
    "desktop/standalone-launcher/pad_launcher/src/main/ets/MainAbility/MainAbility.ts",
    "tests/check_project.py",
    "scripts/aero_overlay.py",
    "scripts/apply-aero-overlay.sh",
    "scripts/recovery/patch-chipset-sdk.py",
    "desktop/x86-overlay/aero/BUILD.gn",
    "desktop/x86-overlay/firmware/SHA256SUMS",
    "desktop/x86-overlay/firmware/wifi/iwlwifi-7260-17.ucode",
    "desktop/x86-overlay/firmware/wifi/iwlwifi-7265-17.ucode",
    "desktop/x86-overlay/firmware/brcm/brcmfmac43241b4-sdio.bin",
    "desktop/x86-overlay/firmware/licenses/Intel-IWLWIFI.copyright",
    "desktop/x86-overlay/firmware/licenses/Broadcom-BCM43XX.copyright",
) + PHONE_COMPANION_FILES


def newc_entry(name, data, mode, inode):
    encoded = name.encode("utf-8") + b"\0"
    fields = [
        inode,
        mode,
        0,
        0,
        1,
        0,
        len(data),
        0,
        0,
        0,
        0,
        len(encoded),
        0,
    ]
    header = b"070701" + b"".join(f"{value:08x}".encode("ascii") for value in fields)
    yield header
    yield encoded
    yield b"\0" * ((-(110 + len(encoded))) % 4)
    yield data
    yield b"\0" * ((-len(data)) % 4)


def build_custom(output_name):
    files = [
        ("busybox", ASSETS / "busybox", 0o100755),
        ("init", ROOT / "init", 0o100755),
        ("recovery.sh", ROOT / "recovery.sh", 0o100755),
        ("package.sh", ROOT / "package.sh", 0o100755),
        ("ext4.ko.xz", ASSETS / "ext4.ko.xz", 0o100644),
        ("jbd2.ko.xz", ASSETS / "jbd2.ko.xz", 0o100644),
        ("loop.ko.xz", ASSETS / "loop.ko.xz", 0o100644),
        ("failover.ko.xz", ASSETS / "failover.ko.xz", 0o100644),
        ("net_failover.ko.xz", ASSETS / "net_failover.ko.xz", 0o100644),
        ("virtio_net.ko.xz", ASSETS / "virtio_net.ko.xz", 0o100644),
    ]
    directories = {PurePosixPath("recovery-payload")}
    for relative in PAYLOAD_FILES:
        parent = PurePosixPath("recovery-payload", relative).parent
        while parent != PurePosixPath("."):
            directories.add(parent)
            parent = parent.parent
    files.extend((directory.as_posix(), None, 0o40755) for directory in sorted(directories))
    files.extend(
        (
            (PurePosixPath("recovery-payload") / relative).as_posix(),
            PROJECT / relative,
            0o100755 if relative.endswith(".sh") else 0o100644,
        )
        for relative in PAYLOAD_FILES
    )
    archive = ASSETS / output_name
    with archive.open("wb") as stream:
        for index, (name, path, mode) in enumerate(files, 1):
            data = b"" if path is None else path.read_bytes()
            for block in newc_entry(name, data, mode, index):
                stream.write(block)
        for block in newc_entry("TRAILER!!!", b"", 0, len(files) + 1):
            stream.write(block)
        stream.write(b"\0" * ((-stream.tell()) % 512))
    combined = PROJECT / ".work/recovery-debian" / ("combined-" + output_name)
    with gzip.open(DEBIAN, "rb") as source, combined.open("wb") as target:
        while chunk := source.read(1024 * 1024):
            target.write(chunk)
        target.write(archive.read_bytes())
    print(archive)
    print(combined)


def main():
    suffix = sys.argv[1] if len(sys.argv) > 1 else ''
    if suffix and not re.fullmatch(r"[A-Za-z0-9_-]+", suffix):
        raise SystemExit("Invalid initramfs suffix")
    tail = f"-{suffix}" if suffix else ""
    build_custom(f"initramfs{tail}.cpio")
    build_custom(f"package-initramfs{tail}.cpio")


if __name__ == "__main__":
    main()
