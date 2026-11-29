from pathlib import Path
import hashlib
import os
import re
import shutil


PREREQUISITES = {
    "HID", "HID_GENERIC", "HID_MULTITOUCH", "INPUT", "INPUT_EVDEV", "INPUT_KEYBOARD",
    "SERIO_I8042", "SERIO_LIBPS2", "CPU_SUP_INTEL", "CPU_IDLE", "ACPI", "ACPI_VIDEO",
    "BACKLIGHT_CLASS_DEVICE", "DRM", "I2C", "I2C_I801", "I2C_DESIGNWARE_CORE",
    "I2C_DESIGNWARE_PLATFORM", "I2C_DESIGNWARE_PCI", "MFD_INTEL_LPSS", "MFD_INTEL_LPSS_PCI",
    "PINCTRL_BROXTON", "PINCTRL_INTEL", "MMC", "MMC_SDHCI", "MMC_SDHCI_PCI",
    "MMC_SDHCI_ACPI", "CFG80211", "MAC80211", "IWLWIFI", "IWLMVM", "RFKILL",
    "FW_LOADER", "DMI", "DCDBAS",
}
AERO_SYMBOLS = {
    "I2C_HID", "I2C_HID_ACPI", "KEYBOARD_ATKBD", "INTEL_IDLE", "ACPI_WMI",
    "X86_PLATFORM_DRIVERS_DELL", "DELL_SMBIOS", "DELL_WMI", "DELL_LAPTOP",
    "BRCMFMAC", "BRCMFMAC_SDIO",
}
FIRMWARE = {
    "wifi/iwlwifi-7260-17.ucode",
    "wifi/iwlwifi-7265-17.ucode",
    "brcm/brcmfmac43241b4-sdio.bin",
    "licenses/Intel-IWLWIFI.copyright",
    "licenses/Broadcom-BCM43XX.copyright",
}


def atomic_write(path, data, mode=None):
    path = Path(path)
    if mode is None:
        mode = (path.stat().st_mode & 0o777) if path.exists() else 0o644
    temporary = path.with_name(path.name + ".aero-tmp")
    with temporary.open("wb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    os.chmod(temporary, mode)
    os.replace(temporary, path)


def invalidate_generated(source):
    for generated in (
        Path(source) / "out/kernel/src_tmp/linux-5.10",
        Path(source) / "out/kernel/OBJ/linux-5.10",
        Path(source) / "out/kernel/checkpoint/last_build.info",
        Path(source) / "out/adl/packages/phone",
    ):
        if generated.is_symlink() or generated.is_file():
            generated.unlink()
        elif generated.is_dir():
            shutil.rmtree(generated)


def read_checksums(root):
    firmware = Path(root) / "desktop/x86-overlay/firmware"
    manifest = firmware / "SHA256SUMS"
    if not manifest.is_file():
        raise RuntimeError(f"Project Aero input not found: {manifest}")
    checksums = {}
    for line in manifest.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        digest, relative = line.split(maxsplit=1)
        relative = relative.strip()
        if relative in checksums:
            raise RuntimeError(f"Duplicate Project Aero checksum: {relative}")
        checksums[relative] = digest
    if set(checksums) != FIRMWARE:
        raise RuntimeError("Project Aero firmware checksum manifest has unexpected entries")
    for relative, expected in checksums.items():
        path = firmware / relative
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != expected:
            raise RuntimeError(f"Project Aero checksum mismatch: {relative}")
    return firmware, checksums


def symbol_value(lines, symbol):
    values = []
    for line in lines:
        stripped = line.strip()
        if stripped == f"CONFIG_{symbol}=y":
            values.append("y")
        elif stripped == f"# CONFIG_{symbol} is not set":
            values.append("n")
    if len(values) > 1:
        raise RuntimeError(f"Duplicate kernel configuration symbol: CONFIG_{symbol}")
    return values[0] if values else None


def update_defconfig(baseline):
    lines = baseline.splitlines(keepends=True)
    for symbol in sorted(PREREQUISITES):
        if symbol_value(lines, symbol) != "y":
            raise RuntimeError(f"Unexpected ADL baseline: CONFIG_{symbol} must be built in")
    updated = []
    remaining = set(AERO_SYMBOLS)
    for line in lines:
        stripped = line.strip()
        matched = next(
            (symbol for symbol in AERO_SYMBOLS
             if stripped in (f"CONFIG_{symbol}=y", f"# CONFIG_{symbol} is not set")),
            None,
        )
        if matched is None:
            updated.append(line)
            continue
        remaining.discard(matched)
        ending = "\n" if line.endswith("\n") else ""
        updated.append(f"CONFIG_{matched}=y" + ending)
    for symbol in sorted(remaining):
        if updated and not updated[-1].endswith("\n"):
            updated[-1] += "\n"
        updated.append(f"CONFIG_{symbol}=y\n")
    return "".join(updated)


def update_firmware_build(baseline):
    groups = list(re.finditer(r'group\("intel_firmware"\)\s*\{[\s\S]*?\n\}', baseline))
    if len(groups) != 1:
        raise RuntimeError("Unable to locate the ADL intel_firmware group")
    group = groups[0]
    group_text = group.group(0)
    if group_text.count('"aero:aero_firmware"') > 1:
        raise RuntimeError("Duplicate Project Aero firmware dependency")
    if '"aero:aero_firmware"' in group_text:
        return baseline
    updated_group, count = re.subn(
        r'(deps\s*=\s*\[\n)',
        r'\1    "aero:aero_firmware",\n',
        group_text,
        count=1,
    )
    if count != 1:
        raise RuntimeError("Unable to patch the ADL intel_firmware dependencies")
    return baseline[:group.start()] + updated_group + baseline[group.end():]


def ensure_backup(source, defconfig, firmware_build):
    backup = Path(source) / ".duo-aero-overlay-backup"
    if backup.exists():
        if not (backup / "adl_standard_defconfig").is_file() or not (backup / "intel_firmware.BUILD.gn").is_file():
            raise RuntimeError("Project Aero backup is incomplete")
        return backup
    temporary = backup.with_name(backup.name + ".tmp")
    if temporary.exists():
        shutil.rmtree(temporary)
    temporary.mkdir(parents=True)
    shutil.copy2(defconfig, temporary / "adl_standard_defconfig")
    shutil.copy2(firmware_build, temporary / "intel_firmware.BUILD.gn")
    os.replace(temporary, backup)
    return backup


def replace_firmware_directory(firmware, checksums, gn_source, destination):
    temporary = destination.with_name(destination.name + ".tmp")
    if temporary.exists():
        shutil.rmtree(temporary)
    temporary.mkdir(parents=True)
    for relative in sorted(checksums):
        target = temporary / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(firmware / relative, target)
    shutil.copy2(gn_source, temporary / "BUILD.gn")
    if destination.is_symlink() or destination.is_file():
        destination.unlink()
    elif destination.exists():
        shutil.rmtree(destination)
    os.replace(temporary, destination)


def apply(root, source):
    root = Path(root)
    source = Path(source)
    gn_source = root / "desktop/x86-overlay/aero/BUILD.gn"
    defconfig = source / "kernel/linux/config/linux-5.10/arch/x86/configs/adl_standard_defconfig"
    firmware_build = source / "device/board/intel/adl/linux/firmware/BUILD.gn"
    destination = source / "device/board/intel/adl/linux/firmware/aero"
    stamp = source / ".duo-aero-overlay.sha256"
    for path in (gn_source, defconfig, firmware_build):
        if not path.is_file():
            raise RuntimeError(f"Project Aero input not found: {path}")
    firmware, checksums = read_checksums(root)
    backup = ensure_backup(source, defconfig, firmware_build)
    baseline_config = (backup / "adl_standard_defconfig").read_text(encoding="utf-8")
    baseline_build = (backup / "intel_firmware.BUILD.gn").read_text(encoding="utf-8")
    if not stamp.exists():
        if defconfig.read_bytes() != (backup / "adl_standard_defconfig").read_bytes():
            raise RuntimeError("ADL defconfig changed outside Project Aero; remove the stale overlay backup")
        if firmware_build.read_bytes() != (backup / "intel_firmware.BUILD.gn").read_bytes():
            raise RuntimeError("ADL firmware GN changed outside Project Aero; remove the stale overlay backup")
    updated_config = update_defconfig(baseline_config)
    updated_build = update_firmware_build(baseline_build)
    digest = hashlib.sha256()
    digest.update(updated_config.encode("utf-8"))
    digest.update(updated_build.encode("utf-8"))
    digest.update(gn_source.read_bytes())
    for relative in sorted(checksums):
        digest.update(relative.encode("utf-8"))
        digest.update(checksums[relative].encode("ascii"))
    overlay_digest = digest.hexdigest()
    previous_digest = stamp.read_text(encoding="ascii").strip() if stamp.is_file() else ""
    if previous_digest != overlay_digest:
        invalidate_generated(source)
    replace_firmware_directory(firmware, checksums, gn_source, destination)
    atomic_write(defconfig, updated_config.encode("utf-8"))
    atomic_write(firmware_build, updated_build.encode("utf-8"))
    atomic_write(stamp, (overlay_digest + "\n").encode("ascii"))
    if previous_digest != overlay_digest:
        print("Project Aero kernel configuration changed; generated kernel outputs were invalidated")
    print("Project Aero overlay applied; physical-hardware validation is still required")


def revert(source):
    source = Path(source)
    defconfig = source / "kernel/linux/config/linux-5.10/arch/x86/configs/adl_standard_defconfig"
    firmware_build = source / "device/board/intel/adl/linux/firmware/BUILD.gn"
    destination = source / "device/board/intel/adl/linux/firmware/aero"
    stamp = source / ".duo-aero-overlay.sha256"
    backup = source / ".duo-aero-overlay-backup"
    if not backup.exists():
        if stamp.exists():
            raise RuntimeError("Project Aero is active but its baseline backup is missing")
        print("Project Aero overlay is not active")
        return
    baseline_config = (backup / "adl_standard_defconfig").read_bytes()
    baseline_build = (backup / "intel_firmware.BUILD.gn").read_bytes()
    if not stamp.exists() and defconfig.read_bytes() == baseline_config and firmware_build.read_bytes() == baseline_build:
        print("Project Aero overlay is not active")
        return
    invalidate_generated(source)
    if destination.is_symlink() or destination.is_file():
        destination.unlink()
    elif destination.exists():
        shutil.rmtree(destination)
    atomic_write(defconfig, baseline_config)
    atomic_write(firmware_build, baseline_build)
    if stamp.exists():
        stamp.unlink()
    print("Project Aero overlay reverted; generated kernel outputs were invalidated")
