#!/usr/bin/env python3
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
CYGPATH = shutil.which("cygpath")
BASH = shutil.which("bash")
if CYGPATH:
    git_bash = Path(CYGPATH).with_name("bash.exe")
    if git_bash.is_file():
        BASH = str(git_bash)
import sys
sys.path.insert(0, str(ROOT / "scripts"))
import aero_overlay
ENTRY = ROOT / "desktop/launcher-overlay/product/pad/src/main/ets/pages/EntryView.ets"
STANDALONE_ENTRY = ROOT / "desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets"
PHONE_ENTRY = ROOT / "desktop/phone-companion/phone_companion/src/main/ets/pages/Index.ets"


class ProjectTests(unittest.TestCase):
    def test_upstream_targets_are_pinned_and_distinct(self):
        data = json.loads((ROOT / "manifests/upstream.json").read_text(encoding="utf-8"))
        self.assertEqual(data["openharmony"], "4.1 Release")
        self.assertNotEqual(
            data["targets"]["x86_64"]["manifest"],
            data["targets"]["arm64"]["manifest"],
        )
        for target in data["targets"].values():
            self.assertRegex(target["commit"], r"^[0-9a-f]{40}$")

    def test_product_name_is_revolution_iii(self):
        notice = (ROOT / "NOTICE").read_text(encoding="utf-8")
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        app = json.loads((ROOT / "desktop/standalone-launcher/AppScope/app.json5").read_text(encoding="utf-8"))
        strings = json.loads(
            (ROOT / "desktop/standalone-launcher/AppScope/resources/base/element/string.json").read_text(encoding="utf-8")
        )
        self.assertTrue(notice.startswith("Revolution III\n"))
        self.assertNotIn("Duo Desktop", notice)
        self.assertIn("Revolution III", readme)
        self.assertEqual(app["app"]["label"], "$string:app_name")
        self.assertEqual(strings["string"][0]["value"], "Revolution III")

    def test_project_aero_is_named_and_experimental(self):
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("Project Aero", readme)
        self.assertIn("Dell XPS 13 9343", readme)
        self.assertIn("Physical-hardware verification is still required", readme)
        self.assertIn("QEMU results do not establish compatibility", readme)

    def test_project_aero_overlay_is_opt_in_and_idempotent(self):
        build_script = (ROOT / "scripts/build.sh").read_text(encoding="utf-8")
        self.assertIn('if [[ "${X86_AERO:-0}" == "1" && "$product" != "adl" ]]; then', build_script)
        self.assertIn('bash "$ROOT/scripts/apply-aero-overlay.sh" "$source" "$product"', build_script)
        self.assertIn('elif [[ -f "$source/.duo-aero-overlay.sha256" ]]; then', build_script)
        self.assertIn('bash "$ROOT/scripts/apply-aero-overlay.sh" "$source" adl --revert', build_script)
        self.assertLess(
            build_script.index('touch "$source/.duo-intel-bsp-applied"'),
            build_script.index('bash "$ROOT/scripts/apply-aero-overlay.sh"'),
        )
        script = ROOT / "scripts/apply-aero-overlay.sh"
        prerequisites = {
            "HID", "HID_GENERIC", "HID_MULTITOUCH", "INPUT", "INPUT_EVDEV", "INPUT_KEYBOARD",
            "SERIO_I8042", "SERIO_LIBPS2", "CPU_SUP_INTEL", "CPU_IDLE", "ACPI", "ACPI_VIDEO",
            "BACKLIGHT_CLASS_DEVICE", "DRM",
            "I2C", "I2C_I801", "I2C_DESIGNWARE_CORE", "I2C_DESIGNWARE_PLATFORM",
            "I2C_DESIGNWARE_PCI", "MFD_INTEL_LPSS", "MFD_INTEL_LPSS_PCI",
            "PINCTRL_BROXTON", "PINCTRL_INTEL", "MMC", "MMC_SDHCI", "MMC_SDHCI_PCI",
            "MMC_SDHCI_ACPI", "CFG80211", "MAC80211", "IWLWIFI", "IWLMVM", "RFKILL",
            "FW_LOADER", "DMI", "DCDBAS",
        }
        aero_symbols = {
            "I2C_HID", "I2C_HID_ACPI", "KEYBOARD_ATKBD", "INTEL_IDLE",
            "ACPI_WMI", "X86_PLATFORM_DRIVERS_DELL", "DELL_SMBIOS", "DELL_WMI",
            "DELL_LAPTOP", "BRCMFMAC", "BRCMFMAC_SDIO",
        }
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary)
            config = source / "kernel/linux/config/linux-5.10/arch/x86/configs/adl_standard_defconfig"
            config.parent.mkdir(parents=True)
            config.write_text(
                "".join(f"CONFIG_{symbol}=y\n" for symbol in sorted(prerequisites))
                + "".join(f"# CONFIG_{symbol} is not set\n" for symbol in sorted(aero_symbols)),
                encoding="utf-8",
            )
            build = source / "device/board/intel/adl/linux/firmware/BUILD.gn"
            build.parent.mkdir(parents=True)
            build.write_text(
                'group("intel_firmware") {\n  deps = [\n    ":existing.bin",\n  ]\n}\n',
                encoding="utf-8",
            )
            baseline = {config: config.read_bytes(), build: build.read_bytes()}
            for relative in (
                "out/kernel/src_tmp/linux-5.10/marker",
                "out/kernel/OBJ/linux-5.10/marker",
                "out/kernel/checkpoint/last_build.info",
                "out/adl/packages/phone/images/marker",
            ):
                generated = source / relative
                generated.parent.mkdir(parents=True, exist_ok=True)
                generated.write_text("generated", encoding="utf-8")
            command = [BASH, script.as_posix(), source.as_posix(), "adl"]
            first = subprocess.run(command, check=True, capture_output=True, text=True)
            self.assertIn("generated kernel outputs were invalidated", first.stdout)
            result = config.read_text(encoding="utf-8")
            for symbol in aero_symbols:
                self.assertEqual(result.count(f"CONFIG_{symbol}=y\n"), 1)
            patched_build = build.read_text(encoding="utf-8")
            self.assertEqual(patched_build.count('"aero:aero_firmware"'), 1)
            packaged = source / "device/board/intel/adl/linux/firmware/aero"
            for relative in (
                "wifi/iwlwifi-7260-17.ucode",
                "wifi/iwlwifi-7265-17.ucode",
                "brcm/brcmfmac43241b4-sdio.bin",
                "licenses/Intel-IWLWIFI.copyright",
                "licenses/Broadcom-BCM43XX.copyright",
                "BUILD.gn",
            ):
                self.assertTrue((packaged / relative).is_file(), relative)
            for relative in (
                "out/kernel/src_tmp/linux-5.10/marker",
                "out/kernel/OBJ/linux-5.10/marker",
                "out/kernel/checkpoint/last_build.info",
                "out/adl/packages/phone/images/marker",
            ):
                self.assertFalse((source / relative).exists(), relative)
            self.assertFalse((source / "out/adl/packages/phone").exists())
            tracked = [config, build, source / ".duo-aero-overlay.sha256"]
            tracked += [path for path in packaged.rglob("*") if path.is_file()]
            before = {path: path.read_bytes() for path in tracked}
            for relative in (
                "out/kernel/src_tmp/linux-5.10/marker",
                "out/kernel/OBJ/linux-5.10/marker",
                "out/adl/packages/phone/images/marker",
            ):
                generated = source / relative
                generated.parent.mkdir(parents=True, exist_ok=True)
                generated.write_text("keep", encoding="utf-8")
            second = subprocess.run(command, check=True, capture_output=True, text=True)
            self.assertNotIn("invalidated", second.stdout)
            self.assertEqual(before, {path: path.read_bytes() for path in tracked})
            for relative in (
                "out/kernel/src_tmp/linux-5.10/marker",
                "out/kernel/OBJ/linux-5.10/marker",
                "out/adl/packages/phone/images/marker",
            ):
                self.assertEqual((source / relative).read_text(encoding="utf-8"), "keep")

            reverted = subprocess.run(
                [BASH, script.as_posix(), source.as_posix(), "adl", "--revert"],
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertIn("overlay reverted", reverted.stdout)
            self.assertEqual(baseline, {path: path.read_bytes() for path in baseline})
            self.assertFalse(packaged.exists())
            self.assertFalse((source / ".duo-aero-overlay.sha256").exists())
            self.assertFalse((source / "out/kernel/OBJ/linux-5.10").exists())
            self.assertFalse((source / "out/adl/packages/phone").exists())
            reapplied = subprocess.run(command, check=True, capture_output=True, text=True)
            self.assertIn("generated kernel outputs were invalidated", reapplied.stdout)
            self.assertEqual(before, {path: path.read_bytes() for path in before})

            stamp = source / ".duo-aero-overlay.sha256"
            stamp.write_text("stale\n", encoding="ascii")
            failure_before = {path: path.read_bytes() for path in before}
            with mock.patch.object(aero_overlay.shutil, "rmtree", side_effect=OSError("injected")):
                with self.assertRaisesRegex(OSError, "injected"):
                    aero_overlay.apply(ROOT, source)
            self.assertEqual(stamp.read_text(encoding="ascii"), "stale\n")
            self.assertEqual(failure_before, {path: path.read_bytes() for path in before})

    def test_project_aero_rejects_non_adl_before_modifying_source(self):
        script = ROOT / "scripts/apply-aero-overlay.sh"
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary)
            marker = source / "marker"
            marker.write_text("unchanged", encoding="utf-8")
            result = subprocess.run(
                [BASH, script.as_posix(), source.as_posix(), "rkl"],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("supports only the x86 adl product", result.stderr)
            self.assertEqual(list(source.iterdir()), [marker])
            self.assertEqual(marker.read_text(encoding="utf-8"), "unchanged")

    def test_project_aero_firmware_targets_install_to_expected_paths(self):
        source = (ROOT / "desktop/x86-overlay/aero/BUILD.gn").read_text(encoding="utf-8")
        for name in ("iwlwifi-7260-17.ucode", "iwlwifi-7265-17.ucode"):
            self.assertIn(f'ohos_prebuilt_etc("{name}")', source)
            self.assertIn(f'source = "wifi/{name}"', source)
        self.assertIn('ohos_prebuilt_etc("brcmfmac43241b4-sdio.bin")', source)
        self.assertIn('source = "brcm/brcmfmac43241b4-sdio.bin"', source)
        self.assertIn('module_install_dir = "lib/firmware"', source)
        self.assertIn('module_install_dir = "lib/firmware/brcm"', source)
        self.assertEqual(source.count('part_name = "adl_products"'), 3)
        self.assertEqual(source.count('install_images = [ "ramdisk", "system" ]'), 3)
        self.assertIn('group("aero_firmware")', source)

    def test_promo_keeps_ai_implemented_and_runtime_unverified(self):
        narration = (ROOT / "promo/narration.md").read_text(encoding="utf-8")
        verification = (ROOT / "promo/overlay/verification.html").read_text(encoding="utf-8")
        config = (ROOT / "promo/demo-video.config.mjs").read_text(encoding="utf-8")
        self.assertNotIn("智能能力仍待实现", narration)
        self.assertIn("无线跨设备，仍在路线图中", narration)
        self.assertIn("无线 TNT 跨设备能力，仍在路线图中", verification)
        self.assertNotIn("本地与云端 AI 仍未实现", verification)
        self.assertEqual(config.count("overlay: 'overlay/"), 10)
        self.assertNotIn("runtimeReady", config)
        self.assertNotIn("asset:", config)

    def test_launcher_uses_system_services(self):
        source = ENTRY.read_text(encoding="utf-8")
        self.assertIn("launcherAbilityManager.getLauncherAbilityList()", source)
        self.assertIn("launcherAbilityManager.startLauncherAbility(", source)
        self.assertIn("windowManager.createRecentWindow()", source)
        self.assertIn("AppStorage.setOrCreate('duo_desktop_pins'", source)
        self.assertIn("SPDX-License-Identifier: Apache-2.0", source)
        self.assertNotIn("lorem ipsum", source.lower())
        self.assertNotRegex(source.lower(), r"\b(todo|fixme)\b")

    def test_desktop_features_and_assets(self):
        source = ENTRY.read_text(encoding="utf-8")
        self.assertIn("$rawfile('smartisan-mark.png')", source)
        self.assertIn("$rawfile('tnt-desktop-wallpaper.jpg')", source)
        self.assertNotIn("SMARTISAN DESKTOP", source)
        self.assertNotIn("duo-wallpaper-v1.png", source)
        self.assertIn("private workspaceView()", source)
        self.assertIn("AppStorage.setOrCreate('duo_quick_notes'", source)
        self.assertIn("private searchPanel()", source)
        self.assertIn("private notesPanel()", source)
        self.assertIn("height(this.appGridHeight)", source)
        resources = ENTRY.parents[2] / "resources/rawfile"
        for name, magic in (
            ("smartisan-mark.png", b"\x89PNG\r\n\x1a\n"),
            ("tnt-desktop-wallpaper.jpg", b"\xff\xd8\xff"),
        ):
            asset = resources / name
            self.assertTrue(asset.is_file(), str(asset))
            self.assertEqual(asset.read_bytes()[:len(magic)], magic)

    def test_promo_desktop_uses_genuine_smartisan_icons_with_license(self):
        source = (ROOT / "promo/overlay/desktop.html").read_text(encoding="utf-8")
        icons = ROOT / "promo/assets/icons"
        expected = (
            "com.android.launcher3",
            "com.smartisanos.writer",
            "com.android.browser",
            "com.android.gallery3d",
            "com.smartisanos.music",
            "com.smartisanos.voice",
            "com.android.settings",
            "com.smartisanos.ideapills",
            "com.smartisanos.filemanager",
            "com.smartisanos.handinhand",
        )
        self.assertNotIn('class="icon i', source)
        for package in expected:
            self.assertIn(f'../assets/icons/{package}.png', source)
            asset = icons / f"{package}.png"
            self.assertTrue(asset.is_file(), str(asset))
            self.assertEqual(asset.read_bytes()[:8], b"\x89PNG\r\n\x1a\n")
        self.assertIn("MulanPSL-2.0", (icons / "SOURCE-NOTICE.md").read_text(encoding="utf-8"))
        self.assertIn("Mulan Permissive Software License", (icons / "MulanPSL-2.0.txt").read_text(encoding="utf-8"))

    def test_arkui_delimiters_are_balanced(self):
        for entry in (ENTRY, STANDALONE_ENTRY, PHONE_ENTRY):
            source = entry.read_text(encoding="utf-8")
            source = re.sub(r"'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"|`[^`]*`", "", source)
            source = re.sub(r"//[^\n]*|/\*[\s\S]*?\*/", "", source)
            for opening, closing in [("{", "}"), ("(", ")"), ("[", "]")]:
                depth = 0
                for char in source:
                    if char == opening:
                        depth += 1
                    elif char == closing:
                        depth -= 1
                    self.assertGreaterEqual(depth, 0, f"unbalanced {opening}{closing} in {entry}")
                self.assertEqual(depth, 0, f"unbalanced {opening}{closing} in {entry}")

    def test_standalone_launcher_uses_direct_system_services(self):
        app = json.loads((ROOT / "desktop/standalone-launcher/AppScope/app.json5").read_text(encoding="utf-8"))
        manifest = json.loads(
            (ROOT / "desktop/standalone-launcher/pad_launcher/src/main/module.json5").read_text(encoding="utf-8")
        )
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        services = (ROOT / "desktop/standalone-launcher/pad_launcher/src/main/ets/services/DesktopServices.ts").read_text(
            encoding="utf-8"
        )
        self.assertEqual(app["app"]["bundleName"], "com.ohos.launcher")
        self.assertEqual(manifest["module"]["mainElement"], "com.ohos.launcher.MainAbility")
        self.assertIn("getAllLauncherAbilityInfo(CURRENT_USER_ID)", services)
        self.assertIn("getMediaContent(iconId)", services)
        self.assertIn("data:${mime};base64,", services)
        self.assertIn("static async launch(bundleName: string, abilityName: string, moduleName: string)", services)
        self.assertIn("item.bundleName,\n        item.abilityName,", source)
        self.assertIn("entry.app.bundleName,\n          entry.app.abilityName,", source)
        self.assertGreaterEqual(source.count("hitTestBehavior(HitTestMode.Block)"), 4)

    def test_standalone_launcher_keeps_ai_key_local(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("apiKey: ''", source)
        self.assertIn("preferences.getPreferences(getContext(this), 'duo_ai_settings')", source)
        self.assertIn("private voiceRequestId: number = 0", source)
        self.assertIn("private audioPlaybackId: number = 0", source)
        self.assertIn("private voiceTranscriptionRequest?: http.HttpRequest", source)
        self.assertIn("private audioSpeechRequest?: http.HttpRequest", source)
        self.assertIn("this.stopVoiceRecording(false)", source)
        self.assertIn("麦克风权限已开启，请再次按住说话", source)
        self.assertIn("API 地址必须使用 https://", source)
        self.assertIn("请求失败，请重试", source)
        self.assertIn("private failAiRequest(", source)
        self.assertIn("fs.unlink(path).catch", source)
        self.assertIn("/\\r?\\n\\r?\\n/", source)
        self.assertNotRegex(source, r"sk-[A-Za-z0-9_-]{20,}")

    def test_ai_agent_context_and_permissions(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        service = (ROOT / "desktop/standalone-launcher/pad_launcher/src/main/ets/services/WorkspaceContextService.ts").read_text(
            encoding="utf-8"
        )
        self.assertIn("backgroundBlurStyle(BlurStyle.Thick)", source)
        self.assertIn("PanGesture()", source)
        self.assertIn("event.offsetX < -30", source)
        self.assertIn("首席技术官", source)
        self.assertIn("下一步执行代码", source)
        self.assertIn("WorkspaceContextService.collect", source)
        self.assertIn("WorkspaceContextService.toSystemPrompt", source)
        self.assertIn("options.selectMode = picker.DocumentSelectMode.FOLDER", source)
        self.assertIn("new picker.DocumentViewPicker()", source)
        self.assertIn("documentPicker.select(options)", source)
        self.assertIn("permissionMode: 'workspace'", source)
        self.assertIn("contextEnabled: true", source)
        self.assertIn("logs/HEAD", service)
        self.assertIn("README.md", service)
        self.assertIn("SENSITIVE_PATH_PATTERN", service)
        self.assertIn("SECRET_PATTERN", service)
        self.assertIn("[REDACTED]", service)
        self.assertIn("REDACTED PRIVATE KEY BLOCK", service)
        self.assertIn("fs.lstatSync", service)
        self.assertIn("isSymbolicLink()", service)
        self.assertIn("tracked.add(entryPath)", service)
        self.assertIn("trackedComplete", service)
        self.assertIn("Git index 不完整或超过读取上限", service)
        self.assertIn("normalizePath", service)
        self.assertIn("assertNoSymlinks", service)
        self.assertIn("fs.OpenMode.NOFOLLOW", service)
        self.assertIn("return '[REDACTED]';", service)
        self.assertNotIn("separator.index + separator[0].length", service)

    def test_one_step_uses_native_missions_and_persists_fallback(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("missionManager.getMissionInfos('', 32)", source)
        self.assertIn("missionManager.moveMissionToFront(entry.task.missionId)", source)
        self.assertIn("missionManager.clearMission(task.missionId)", source)
        self.assertIn("AppStorage.setOrCreate('duo_desktop_tasks'", source)
        self.assertIn("private async refreshMissions(): Promise<void>", source)
        self.assertIn("Text(this.taskViewMode === 'oneStep' ? '一步' : '任务管理器')", source)
        self.assertIn("Text(this.taskViewMode === 'oneStep' ? '台前调度' : '最近任务')", source)
        self.assertIn("unclearable: mission.unclearable === true", source)
        self.assertIn("!task.locked && !task.unclearable", source)
        self.assertNotIn("private openSystemTasks()", source)

    def test_flash_capsules_persist_and_reload(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("preferences.getPreferences(getContext(this), 'duo_flash_capsules')", source)
        self.assertIn("await store.put(`capsule_${index}`", source)
        self.assertIn("await store.put('capsule_count', snapshot.length)", source)
        self.assertIn("await store.flush()", source)
        self.assertIn("await store.delete(`capsule_${index}`)", source)
        self.assertIn("count > 0 || this.notes.length === 0", source)
        self.assertIn("private parseStoredNote(", source)
        self.assertIn("Text('闪念胶囊')", source)

    def test_ai_provider_presets_keep_credentials_local(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("id: 'qwen'", source)
        self.assertIn("https://dashscope.aliyuncs.com/compatible-mode/v1", source)
        self.assertIn("id: 'deepseek'", source)
        self.assertIn("https://api.deepseek.com/v1", source)
        self.assertIn("id: 'custom'", source)
        self.assertIn("private selectAiProvider(", source)
        self.assertIn("await store.put('provider', this.aiConfig.provider)", source)
        self.assertIn("当前服务商预设未提供兼容语音接口", source)
        self.assertIn("this.aiConfig.voiceReply = false", source)
        self.assertNotRegex(source, r"sk-[A-Za-z0-9_-]{20,}")

    def test_flash_capsules_drag_as_plain_text(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("import UDC from '@ohos.data.unifiedDataChannel'", source)
        self.assertIn("import UTD from '@ohos.data.uniformTypeDescriptor'", source)
        self.assertIn("plainText.textContent = text", source)
        self.assertIn("event.setData(this.capsuleDragData(note.text))", source)
        self.assertIn(".allowDrop([UTD.UniformDataType.PLAIN_TEXT])", source)
        self.assertIn("this.acceptCapsuleText(event)", source)
        self.assertIn("this.aiDraft = this.aiDraft.length > 0", source)

    def test_touchpad_gestures_control_desktop(self):
        source = STANDALONE_ENTRY.read_text(encoding="utf-8")
        self.assertIn("TOUCH_PAD_SOURCE = 2", source)
        self.assertIn("private handlePadGesture(", source)
        self.assertIn("this.padGestureFingers === 2 && dx > 0", source)
        self.assertIn("this.padGestureFingers === 3 && Math.abs(dx) > Math.abs(dy) * 1.4", source)
        self.assertIn("if (dy > 0) {\n        this.showOneStep();\n      } else {\n        this.showTaskManager();", source)
        self.assertIn("Text(this.taskViewMode === 'oneStep' ? '一步' : '任务管理器')", source)
        self.assertIn("this.cycleWallpaper(dx < 0 ? 1 : -1)", source)
        self.assertIn("AppStorage.setOrCreate('duo_wallpaper_index'", source)
        self.assertIn("Image($rawfile(this.wallpaper))", source)
        resources = STANDALONE_ENTRY.parents[2] / "resources/rawfile"
        self.assertEqual((resources / "tnt-meeting-wallpaper.jpg").read_bytes()[:2], b"\xff\xd8")

    def test_shell_scripts_parse(self):
        for script in (ROOT / "scripts").rglob("*.sh"):
            path = script.as_posix()
            if CYGPATH:
                path = subprocess.check_output([CYGPATH, "-u", str(script)], text=True).strip()
            subprocess.run([BASH, "-n", path], check=True, timeout=15)

    def test_build_overlay_tracks_upstream_x264_abi(self):
        source = (ROOT / "scripts/apply-overlay.sh").read_text(encoding="utf-8")
        self.assertIn("X264_BUILD", source)
        self.assertIn('libx264_shared_name = "libx264.so.{match.group(1)}"', source)

    def test_build_overlay_links_e2fsdroid_dac_config(self):
        source = (ROOT / "scripts/apply-overlay.sh").read_text(encoding="utf-8")
        self.assertIn("e2fsprogs/contrib/android/dac_config.cpp", source)
        self.assertIn("Unable to patch e2fsdroid DAC source", source)

    def test_build_overlay_refreshes_effective_webpack_entries(self):
        source = (ROOT / "scripts/apply-overlay.sh").read_text(encoding="utf-8")
        self.assertIn("config.entry = projectConfig.entryObj;", source)
        self.assertIn("entryName.split(String.fromCharCode(92)).join('/')", source)
        self.assertIn("outputName = outputName.toLowerCase();", source)
        self.assertIn("path.resolve(entryValue.split('?')[0])", source)
        self.assertIn("RevolutionAssetCollisionGuard", source)
        self.assertIn("asset.info.copied !== true", source)
        self.assertIn("compilation.deleteAsset(asset.name)", source)
        self.assertIn("re.subn(pattern, lambda match: patch, text", source)
        self.assertIn("Conflicting entry output", source)

    def test_recovery_package_pretests_smartperf_worker_assets(self):
        source = (ROOT / "scripts/recovery/package.sh").read_text(encoding="utf-8")
        self.assertNotIn("10.0.2.2:18081", source)
        self.assertIn('cp "$PAYLOAD_ROOT/$relative" "$PROJECT/$relative"', source)
        self.assertIn("scripts/aero_overlay.py", source)
        self.assertIn("config.entry = projectConfig.entryObj;", source)
        self.assertIn("entryName.split(String.fromCharCode(92)).join('/')", source)
        self.assertIn("asset.name.split(String.fromCharCode(92)).join('/')", source)
        self.assertIn("RevolutionWorkerCollisionTrace", source)
        self.assertIn("asset.info.copied !== true", source)
        self.assertIn("compilation.deleteAsset(asset.name)", source)
        self.assertIn("RevolutionWorkerBeforeEmit", source)
        self.assertIn("REVOLUTION_WORKER_ASSETS", source)
        self.assertIn("re.subn(pattern, lambda match: patch, text", source)
        self.assertNotIn('if "RevolutionWorkerCollisionTrace" in text:', source)
        self.assertIn("--build-target SmartPerf__js_assets", source)
        self.assertEqual(source.count("--generate-ninja-trace=false"), 3)
        self.assertEqual(source.count("--jobs 2"), 3)
        self.assertIn("PREBUILD_FSCK_STATUS=UNSUPPORTED_BY_GUEST", source)
        self.assertIn("Root filesystem is not mounted read-write", source)
        self.assertIn('bash "$PROJECT/scripts/apply-aero-overlay.sh" "$WORK_ROOT/x86" adl', source)
        self.assertIn('echo "PROJECT_AERO_READY"', source)
        self.assertIn("KERNEL_AERO_CONFIG_READY", source)
        self.assertIn("from aero_overlay import AERO_SYMBOLS", source)
        for name in ("config.cfg", "parameter.txt", "MiniLoaderAll.bin"):
            self.assertIn(name, source)
        self.assertIn("find . -maxdepth 1 -type f ! -name SHA256SUMS", source)
        self.assertLess(
            source.index("--build-target SmartPerf__js_assets"),
            source.index('bash "$PROJECT/scripts/apply-aero-overlay.sh"'),
        )
        self.assertLess(
            source.index('echo "PROJECT_AERO_READY"'),
            source.index('cd "$WORK_ROOT/x86" && ./build.sh --product-name adl --compile-config enable_mesa3d --generate-ninja-trace=false --jobs 2)'),
        )

    def test_arm_flash_package_builds_rockchip_firmware(self):
        source = (ROOT / "scripts/recovery/finalize-arm-package.sh").read_text(encoding="utf-8")
        self.assertIn('for name in config.cfg parameter.txt MiniLoaderAll.bin; do', source)
        self.assertIn('./afptool -pack . update_tmp.img', source)
        self.assertIn('./rkImageMaker -RK3568 Image/MiniLoaderAll.bin update_tmp.img update.img -os_type:androidos', source)
        self.assertIn('if [ "$magic" != "RKFW" ]; then', source)
        self.assertIn("ARM_FLASH_PACKAGE_READY", source)

    def test_recovery_inputs_are_packed_instead_of_downloaded(self):
        for name in ("recovery.sh", "package.sh"):
            source = (ROOT / "scripts/recovery" / name).read_text(encoding="utf-8")
            self.assertNotIn("10.0.2.2:18081", source)
            self.assertIn("PAYLOAD_ROOT=/tmp/revolution-payload", source)
            self.assertIn('cp "$PAYLOAD_ROOT/$relative"', source)
        init = (ROOT / "scripts/recovery/init").read_text(encoding="utf-8")
        self.assertIn("cp -a /recovery-payload/. /mnt/root/tmp/revolution-payload/", init)
        packer = (ROOT / "scripts/recovery/pack-initramfs.py").read_text(encoding="utf-8")
        self.assertIn('PurePosixPath("recovery-payload")', packer)
        self.assertIn("scripts/aero_overlay.py", packer)
        self.assertIn("tests/check_project.py", packer)
        self.assertIn('PROJECT / ".work/recovery-debian"', packer)
        recovery = (ROOT / "scripts/recovery/recovery.sh").read_text(encoding="utf-8")
        self.assertEqual(recovery.count("--generate-ninja-trace=false"), 2)

    def test_recovery_classifies_x264_as_chipset_sdk_dependency(self):
        patch = (ROOT / "scripts/recovery/patch-chipset-sdk.py").read_text(encoding="utf-8")
        self.assertIn('"so_file_name": "libx264.so.165"', patch)
        self.assertIn('"path": "//third_party/x264:libx264_shared"', patch)
        for name in ("recovery.sh", "package.sh"):
            source = (ROOT / "scripts/recovery" / name).read_text(encoding="utf-8")
            self.assertIn("scripts/recovery/patch-chipset-sdk.py", source)
            self.assertIn("X86_CHIPSET_SDK_X264_READY", source)
        package = (ROOT / "scripts/recovery/package.sh").read_text(encoding="utf-8")
        self.assertLess(
            package.index('echo "X86_CHIPSET_SDK_X264_READY"'),
            package.index("--build-target SmartPerf__js_assets"),
        )

    def test_build_defaults_to_preloader_enabled_flow(self):
        source = (ROOT / "scripts/build.sh").read_text(encoding="utf-8")
        self.assertIn('if [[ "${FAST_REBUILD:-0}" == "1" ]]; then', source)
        self.assertIn("build_args+=(--fast-rebuild)", source)
        self.assertEqual(source.count("--generate-ninja-trace=false"), 2)
        self.assertNotIn("./build.sh --product-name \"$product\" --compile-config enable_mesa3d --fast-rebuild", source)
        self.assertNotIn("./build.sh --product-name rk3568 --fast-rebuild", source)

    def test_build_environment_includes_mesa_dependencies(self):
        source = (ROOT / "scripts/setup-env.sh").read_text(encoding="utf-8")
        self.assertIn("python3-mako", source)
        self.assertIn("ca-certificates meson", source)

    def test_wireless_tnt_protocol_and_desktop_service_are_bounded(self):
        services = ROOT / "desktop/standalone-launcher/pad_launcher/src/main/ets/services"
        protocol = (services / "CrossDeviceProtocol.ts").read_text(encoding="utf-8")
        service = (services / "CrossDeviceService.ts").read_text(encoding="utf-8")
        self.assertIn("CROSS_DEVICE_MAX_FRAME_BYTES = 64 * 1024 * 1024", protocol)
        self.assertIn("getUint32(0, false)", protocol)
        self.assertIn("setUint32(1, bytes.length, false)", protocol)
        self.assertIn("safeCrossDeviceFileName", protocol)
        self.assertIn("TextDecoder.create('utf-8', { ignoreBOM: true }).decode(payload)", protocol)
        self.assertIn("new util.TextEncoder('utf-8').encode(JSON.stringify(message))", protocol)
        self.assertNotIn("decodeToString", protocol)
        self.assertNotIn("encodeInto", protocol)
        self.assertIn(r"name.split(/[\\/]/)", protocol)
        self.assertIn("cleaned !== '.' && cleaned !== '..'", protocol)
        self.assertIn("CROSS_DEVICE_PORT", service)
        self.assertIn("CROSS_DEVICE_DISCOVERY_PORT", service)
        self.assertIn("decodeCrossDeviceDiscovery(value.message)", service)
        self.assertIn("DISCOVERY_RESPONSE_INTERVAL_MS", service)
        self.assertIn("message.token !== this.pairingCode", service)
        self.assertIn("Number.isInteger(fileSize)", service)
        self.assertIn("fileSize > CROSS_DEVICE_MAX_FRAME_BYTES", service)
        self.assertIn("chunk.byteLength > incoming.expectedSize - incoming.receivedSize", service)
        self.assertIn("receivedSize !== incoming.expectedSize", service)
        self.assertIn("stage: 'file_begin'", service)
        self.assertIn("stage: 'file_end'", service)
        self.assertIn("await this.sendAndWaitAck", service)
        self.assertIn("FILE_RECEIVE_TIMEOUT_MS", service)
        self.assertIn("private failPendingAcks", service)
        self.assertIn("rotatePairingCode()", service)
        self.assertIn("MAX_PAIR_FAILURES", service)
        self.assertIn("PAIRING_TIMEOUT_MS = 15000", service)
        self.assertIn("getRemoteAddress()", service)
        self.assertIn("pairFailures: Map<string, PairFailures>", service)
        self.assertNotIn("client.on('end'", service)
        self.assertIsNone(re.search(r"disconnectClient\([^)]+,", service))
        self.assertIn("fs.OpenMode.NOFOLLOW", service)
        self.assertIn("fs.renameSync(incoming.path, incoming.finalPath)", service)
        self.assertIn("receivedId: string", service)
        self.assertIn("sourcePath !== service.receivedPath", service)
        self.assertIn("receivedId !== service.receivedId", service)
        self.assertIn("static async exportReceivedFile", service)
        self.assertIn("revolution-inbox", service)
        self.assertIn("this.decoder.push(value.message)", service)
        self.assertIn("server.listen({ address: '0.0.0.0', port: CROSS_DEVICE_PORT }).then", service)
        self.assertIn("await client.send({ data })", service)
        self.assertIn("file: fs.File", service)
        self.assertIn("fs.closeSync(incoming.file)", service)
        self.assertIn("fs.closeSync(file)", service)
        self.assertNotIn("@ohos.file.fileIo", service)
        self.assertIn("type: 'apps_request'", service)
        self.assertIn("message.type === 'apps'", service)
        self.assertNotIn("DesktopServices.listApps", service)
        self.assertIn("service.transfer.then", service)
        self.assertIn("private sendQuietly", service)
        self.assertNotIn("      this.send({", service)

    def test_wireless_tnt_is_wired_into_desktop_and_recovery_payload(self):
        root = ROOT / "desktop/standalone-launcher/pad_launcher/src/main"
        entry = (root / "ets/pages/EntryView.ets").read_text(encoding="utf-8")
        ability = (root / "ets/MainAbility/MainAbility.ts").read_text(encoding="utf-8")
        self.assertIn("desktopWindow.setWindowTouchable(true)", ability)
        self.assertIn("desktopWindow.setWindowFocusable(true)", ability)
        self.assertNotIn("import display from '@ohos.display'", entry)
        self.assertNotIn("display.getDefaultDisplaySync", entry)
        self.assertIn("private openBigBang(text: string): void", entry)
        self.assertIn("private async copyBangWord(word: string): Promise<void>", entry)
        self.assertIn("pasteboard.getSystemPasteboard().setData(data)", entry)
        self.assertIn("Text('大爆炸')", entry)
        self.assertIn("LongPressGesture({ duration: 650 })", entry)
        self.assertIn("private startTalk(): void", entry)
        self.assertIn("private stopTalk(): void", entry)
        self.assertIn("this.toggleVoiceRecording()", entry)
        self.assertIn(".onAreaChange((_previous: Area, area: Area)", entry)
        self.assertIn("this.screenWidth = area.width", entry)
        self.assertIn("this.screenHeight = area.height", entry)
        self.assertIn("CrossDeviceService.initialize(this.context)", ability)
        self.assertIn("this.crossDevicePanel()", entry)
        self.assertIn("CrossDeviceService.sendFile", entry)
        self.assertIn("CrossDeviceService.exportReceivedFile", entry)
        self.assertIn("DocumentSaveOptions", entry)
        self.assertIn("明文局域网传输", entry)
        self.assertIn("CrossDeviceService.launchApp", entry)
        self.assertIn("import { CrossDeviceApp, CrossDeviceDiscoveredDevice } from '../services/CrossDeviceProtocol'", entry)
        self.assertIn("CrossDeviceService.setDiscoveryEnabled", entry)
        self.assertIn("发现端口 18082", entry)
        self.assertIn("不等同于华为分享、CastEngine 或私有软总线", entry)
        self.assertIn("远程画面与输入注入仍需系统级能力", entry)
        for script in ("recovery.sh", "package.sh", "pack-initramfs.py"):
            source = (ROOT / "scripts/recovery" / script).read_text(encoding="utf-8")
            self.assertIn("services/CrossDeviceProtocol.ts", source)
            self.assertIn("services/CrossDeviceService.ts", source)
            self.assertIn("ets/MainAbility/MainAbility.ts", source)
        for script in ("recovery.sh", "package.sh"):
            source = (ROOT / "scripts/recovery" / script).read_text(encoding="utf-8")
            self.assertIn("bash scripts/build-phone-companion.sh", source)
            self.assertIn("PHONE_COMPANION_HAP_READY", source)
        companion_build = (ROOT / "scripts/build-phone-companion.sh").read_text(encoding="utf-8")
        self.assertIn("bash ./hvigorw --no-daemon -p product=default assembleHap", companion_build)
        self.assertNotIn("--mode module", companion_build)

    def test_phone_companion_uses_bounded_wireless_protocol_and_permission_fallback(self):
        project = ROOT / "desktop/phone-companion"
        app = json.loads((project / "AppScope/app.json5").read_text(encoding="utf-8"))
        manifest = json.loads(
            (project / "phone_companion/src/main/module.json5").read_text(encoding="utf-8")
        )
        service = (project / "phone_companion/src/main/ets/services/PhoneLinkService.ts").read_text(encoding="utf-8")
        protocol = (project / "phone_companion/src/main/ets/services/CrossDeviceProtocol.ts").read_text(encoding="utf-8")
        entry = PHONE_ENTRY.read_text(encoding="utf-8")
        desktop_protocol = (
            ROOT / "desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceProtocol.ts"
        ).read_text(encoding="utf-8")
        self.assertIn("TextDecoder.create('utf-8', { ignoreBOM: true }).decode(payload)", protocol)
        self.assertIn("new util.TextEncoder('utf-8').encode(JSON.stringify(message))", protocol)
        self.assertNotIn("decodeToString", protocol)
        self.assertNotIn("encodeInto", protocol)
        self.assertEqual(app["app"]["bundleName"], "com.revolutioniii.phone")
        self.assertEqual(app["app"]["icon"], "$media:icon")
        self.assertTrue((project / "AppScope/resources/base/media/icon.png").is_file())
        self.assertNotEqual(app["app"]["bundleName"], "com.ohos.launcher")
        permissions = {item["name"] for item in manifest["module"]["requestPermissions"]}
        self.assertIn("ohos.permission.INTERNET", permissions)
        self.assertIn("ohos.permission.GET_BUNDLE_INFO_PRIVILEGED", permissions)
        ability = manifest["module"]["abilities"][0]
        self.assertIn("action.system.home", ability["skills"][0]["actions"])
        self.assertEqual(ability["srcEntrance"], "./ets/entryability/EntryAbility.ets")
        self.assertEqual(ability["startWindowIcon"], "$media:icon")
        self.assertEqual(ability["startWindowBackground"], "$color:start_window_background")
        colors = json.loads(
            (project / "phone_companion/src/main/resources/base/element/color.json").read_text(encoding="utf-8")
        )
        self.assertIn("start_window_background", {item["name"] for item in colors["color"]})
        self.assertTrue((project / "phone_companion/build-profile.json5").is_file())
        self.assertIn("hapTasks", (project / "phone_companion/hvigorfile.js").read_text(encoding="utf-8"))
        self.assertIn("client.connect({", service)
        self.assertIn("timeout: 8000", service)
        self.assertIn("getAllLauncherAbilityInfo(CURRENT_USER_ID)", service)
        self.assertIn("自动枚举不可用，已返回手动应用清单", service)
        self.assertIn("需要系统签名与 GET_BUNDLE_INFO_PRIVILEGED", service)
        self.assertIn("service.transfer.then", service)
        self.assertIn("private sendBuffer", service)
        self.assertIn("Number.isInteger(fileSize)", service)
        self.assertIn("receivedSize !== incoming.expectedSize", service)
        self.assertIn("revolution-tnt", service)
        self.assertIn("message.type === 'apps_request'", service)
        self.assertIn("message.type === 'file_send_begin'", service)
        self.assertIn("type: 'file_begin'", service)
        self.assertIn("type: 'file_end'", service)
        self.assertIn("chunk.byteLength > incoming.expectedSize - incoming.receivedSize", service)
        self.assertIn("FILE_RECEIVE_TIMEOUT_MS", service)
        self.assertIn("fs.OpenMode.NOFOLLOW", service)
        self.assertIn("fs.renameSync(incoming.path, incoming.finalPath)", service)
        self.assertIn("receivedId: string", service)
        self.assertIn("sourcePath !== service.receivedPath", service)
        self.assertIn("receivedId !== service.receivedId", service)
        self.assertIn("private async launchApp(client: socket.TCPSocket", service)
        self.assertIn("await this.context.startAbility({ bundleName, abilityName, moduleName })", service)
        self.assertIn("import common from '@ohos.app.ability.common'", service)
        self.assertIn("common.UIAbilityContext", service)
        self.assertNotIn("common.Context", service)
        self.assertIn("static async exportReceivedFile", service)
        self.assertIn("PhoneLinkService.exportReceivedFile", entry)
        self.assertIn("DocumentSaveOptions", entry)
        self.assertIn("明文局域网传输", entry)
        self.assertIn("PhoneLinkService.discoverDesktops", entry)
        self.assertIn("发现局域网电脑", entry)
        self.assertIn("不等同于华为分享或私有软总线", entry)
        self.assertIn("static async discoverDesktops", service)
        self.assertIn("constructUDPSocketInstance", service)
        self.assertIn("setExtraOptions({ broadcast: true })", service)
        self.assertIn("message.tcpPort !== CROSS_DEVICE_PORT", service)
        self.assertIn("typeof message.type !== 'string'", protocol)
        self.assertEqual(protocol, desktop_protocol)
        self.assertIn("PhoneLinkService.initialize(getContext(this) as common.UIAbilityContext)", entry)
        self.assertIn("PhoneLinkService.setManualApps", entry)
        self.assertIn("远程画面与输入注入仍需要系统级能力", entry)
        build_script = (ROOT / "scripts/build-phone-companion.sh").read_text(encoding="utf-8")
        self.assertIn("assembleHap", build_script)
        self.assertIn("PhoneCompanion.hap", build_script)
        behavior_test = ROOT / "tests/phone_link_service_test.mjs"
        self.assertTrue(behavior_test.is_file())
        self.assertIn("testIncomingFileValidation", behavior_test.read_text(encoding="utf-8"))
        integration_test = ROOT / "tests/cross_device_service_test.mjs"
        self.assertTrue(integration_test.is_file())
        integration_source = integration_test.read_text(encoding="utf-8")
        self.assertIn("testBidirectionalTransfersAndExport", integration_source)
        self.assertIn("testDesktopSenderWaitsForAcceptanceAndTimeout", integration_source)
        self.assertIn("testPairingRateLimit", integration_source)
        self.assertIn("testPairingDeadlineAndCloseCleanup", integration_source)
        self.assertIn("testStaleAsyncResponsesStayOnOriginalConnection", integration_source)
        self.assertIn("testReceivedFilesAreAtomicAndIdentitySafe", integration_source)
        for script in ("pack-initramfs.py", "package.sh", "recovery.sh"):
            source = (ROOT / "scripts/recovery" / script).read_text(encoding="utf-8")
            self.assertIn("services/PhoneLinkService.ts", source)
            self.assertIn("desktop/phone-companion/AppScope/app.json5", source)
            self.assertIn("desktop/phone-companion/AppScope/resources/base/media/icon.png", source)
            self.assertIn("desktop/phone-companion/phone_companion/src/main/resources/base/element/color.json", source)
            self.assertIn("tests/phone_link_service_test.mjs", source)
            self.assertIn("tests/cross_device_service_test.mjs", source)
        self.assertNotRegex(service, r"\b(any|unknown)\b")

    def test_public_tree_has_no_proprietary_payloads(self):
        forbidden_suffixes = {".apk", ".hap", ".img", ".iso", ".p12", ".p7b", ".cer"}
        skipped = {".git", ".repo", ".research", ".work", "dist", "signature", "__pycache__"}
        for directory, dirs, files in os.walk(ROOT):
            dirs[:] = [name for name in dirs if name not in skipped]
            for name in files:
                path = Path(directory) / name
                self.assertNotIn(path.suffix.lower(), forbidden_suffixes, str(path))


if __name__ == "__main__":
    unittest.main()
