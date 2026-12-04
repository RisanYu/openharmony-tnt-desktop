# Revolution III

Revolution III is an independently implemented TNT-style desktop launcher for OpenHarmony 4.1 Release. It targets Intel x86_64 systems through the upstream `adl` product and the HiHope DAYU200/RK3568 ARM64 board. An experimental compatibility overlay is included for the Dell XPS 13 9343 with an Intel Core i7-5500U (Broadwell).

This is a local research project, not an official Smartisan or OpenHarmony product. It does not contain Smartisan OS code, Android applications, Android runtimes, or firmware. The supplied Smartisan mark and TNT built-in wallpaper remain the property of their rights holders and are included for local research; see [NOTICE](NOTICE) for attribution and limitations.

## Implemented

- TNT-style desktop layout with a bottom dock, application grid, search, and the supplied Smartisan mark and TNT built-in wallpaper.
- Application enumeration and launching through OpenHarmony's launcher service.
- A One Step-style foreground scheduler backed by native mission APIs: restore real tasks, close tasks, show lock/background state, and open a mission-backed recent-task list.
- A native flash-note capsule with capture, editing, completion, importance marking, deletion, filtering, and preferences-backed persistence.
- A TNT Talk gesture: hold the desktop for 650 ms to open the AI sidebar and start voice capture; release to transcribe. Recording still requires a user-supplied OpenAI-compatible key and microphone permission.
- A local Big Bang interaction: long-press a flash capsule to split its text into words, then tap a word to copy it through the OpenHarmony system pasteboard for use in other input fields.
- A standalone `com.ohos.launcher` ServiceExtension HAP that replaces the upstream launcher without modifying the legacy ArkUI launcher source.
- A right-side AI sidebar with OpenAI-compatible cloud APIs, streaming chat, configurable models, voice transcription, spoken replies, and workspace Context collection from Git status, recent Git log, and `README.md`. Context is redacted before it is sent to the selected provider. Workspace/full-access modes are local policy labels; they do not grant write access or execute tools. API keys and preferences stay on the device and are never committed.
- Wireless TNT LAN discovery over UDP port 18082, pairing over TCP port 18081, bidirectional file transfer, and desktop-requested phone application launching through the companion app. Discovery is opt-in on the desktop and never pairs automatically.
- A reproducible build pipeline that installs the standalone HAP into both pinned source trees; the legacy `phone`/`pad` overlay is retained for reference.
- Pinned, separate x86_64 and ARM64 upstream manifests.

The scheduler, flash capsules, AI sidebar, and wireless companion are independent implementations. They do not reproduce proprietary Smartisan algorithms or drag-and-drop protocols. Wireless LAN traffic is plaintext and is not end-to-end encrypted. The discovery protocol is project-defined and does not implement Huawei Share, CastEngine, or private distributed soft-bus APIs. AI provider calls, device audio, phone/desktop linkage, LAN discovery, and companion installability still require live runtime validation.

## Not implemented

The 100-item project roadmap includes capabilities that are outside this repository's current implementation, including phone screen mirroring and remote input control, literal RAM pooling, distributed device collaboration, OCR Big Bang, cross-application drag and drop, Android/Linux containers, native browser and office ports, advanced window effects, and hardware power/AI benchmarks. Their inclusion in the roadmap must not be interpreted as a completed feature or a supported claim.

### LAN discovery and HarmonyOS interoperability

Enable **局域网发现** in the desktop wireless TNT panel, then use **发现局域网电脑** in the Revolution phone companion. The phone can select a discovered desktop instead of typing its IP, but must still enter the desktop pairing code. Discovery messages contain only a protocol version, request identifier, device kind/name, and TCP port; they contain no pairing code and do not create a trusted connection.

The UDP discovery protocol and TCP transfer protocol are documented by the shared `CrossDeviceProtocol.ts` implementation. A HarmonyOS, Android, iOS, or Linux device can join only by implementing the same open protocol or by running a compatible companion application. This is not native Huawei Share/CastEngine/private soft-bus interoperability, and stock HarmonyOS devices are not expected to discover Revolution III without such an implementation.

## Requirements

- Ubuntu 22.04, preferably in WSL2 on Windows.
- A normal user with `sudo` access.
- At least 100 GB of free space for one full source/build tree; additional space is required for the second architecture.
- Git, Python 3, curl, JDK 11 (`javac`), and the OpenHarmony build dependencies installed by `scripts/setup-env.sh`.

Run the build scripts as a normal user with `sudo` access, and keep each source tree owned by that same user. Root-owned files left by an earlier build can make third-party install steps fail. If the pinned source trees already exist under `/home/duo/smartisan-duo/.work`, select them explicitly instead of creating another tree on `/mnt/f`:

```bash
WORK_ROOT=/home/duo/smartisan-duo/.work DIST_ROOT="$PWD/dist" bash scripts/build.sh x86
```

## Build

From an Ubuntu WSL shell, keep source trees and Unix sockets on the Linux filesystem; `/mnt/f` cannot reliably support Repo metadata or QMP sockets. Images may be exported to the Windows-mounted project directory.

```bash
cd "/mnt/f/smartisan duo"
export WORK_ROOT=/home/duo/smartisan-duo/.work
export DIST_ROOT="$PWD/dist"
bash scripts/setup-env.sh
bash scripts/build.sh x86
```

Build the RK3568 target separately:

```bash
bash scripts/build.sh arm
```

Or run both sequentially:

```bash
bash scripts/build.sh all
```

The default build keeps the preloader enabled so OpenHarmony generates the product configuration and compile allowlists under `out/preloader/<product>`. After a successful full build, set `FAST_REBUILD=1` only for incremental rebuilds that do not change GN or product configuration.

The x86 target uses the Intel `adl` product and Intel `mk_disk.sh`. The ARM target uses the `rk3568` product from `chipsets/dayu200.xml`. Exact source revisions are recorded in `manifests/upstream.json`.

### Project Aero: experimental Dell XPS 13 9343 support

Project Aero is the experimental x86_64 driver-compatibility effort for the Dell XPS 13 9343. The opt-in overlay enables the selected built-in input, Dell platform, Intel idle, and wireless drivers and packages the repository's Intel 7260/7265 and Broadcom BCM43241 rev 4 firmware. Default `adl` builds remain unchanged, and this integration does not yet establish hardware support. Build it only after applying the Intel BSP, with `X86_AERO=1 X86_PRODUCT=adl FAST_REBUILD=0 bash scripts/build.sh x86`; the overlay invalidates generated kernel outputs when its configuration changes.

The DW1560 board-specific NVRAM is not redistributed because it must match the installed module and regulatory domain; on supported UEFI systems it can be recovered from the `nvram-74b00bd9-805a-4d61-b51f-43268123d113` variable as described by the Linux kernel documentation. These changes do not turn the upstream `adl` product into an officially supported Broadwell distribution.

Physical-hardware verification is still required for display/backlight, keyboard and touchpad, ALC3263 audio, either wireless option, the SD reader, suspend/resume, battery, and thermal behavior. For a DW1560 upgrade, recover its matching NVRAM on the installed system before testing Wi-Fi:

```bash
sudo mount -t efivarfs none /sys/firmware/efi/efivars
sudo sh -c 'cat /sys/firmware/efi/efivars/nvram-74b00bd9-805a-4d61-b51f-43268123d113 > /lib/firmware/brcm/brcmfmac43241b4-sdio.txt'
```

QEMU results do not establish compatibility with the 9343. The experimental image is unsigned; disable Secure Boot only if you accept that risk, retain your BitLocker recovery key, and do not change the SATA storage mode merely to boot it.

### Run the x86 image locally

```bash
export WORK_ROOT=/home/duo/smartisan-duo/.work
export DIST_ROOT="$PWD/dist"
bash scripts/run-x86.sh
```

The script verifies the selected image against `SHA256SUMS`, boots through OVMF with KVM when available, and uses a temporary snapshot so the verified image is not modified. Set `VERIFY_CHECKSUM=0` only for an unlisted custom image, `PERSIST=1` to keep a QEMU overlay between runs, or `HEADLESS=1` for automated capture.

```bash
bash scripts/capture-x86.sh "$WORK_ROOT/qemu-x86/desktop.png"
bash scripts/verify-images.sh all
```

The capture command requires `run-x86.sh` to be running. Serial output is written to `$WORK_ROOT/qemu-x86/serial.log`. For automated interaction, set the same `WORK_ROOT` and use `tests/qemu_control.py` for QMP screenshots, scaled mouse clicks, ASCII text injection, key injection, and VM reset. On Windows, expose QMP with `-qmp tcp:127.0.0.1:4444,server=on,wait=off` and pass `--tcp 127.0.0.1:4444` to the control tool.

### Output

```text
dist/x86_64/revolution-iii-x86_64.img
dist/x86_64/SHA256SUMS
dist/arm64/*.img
dist/arm64/SHA256SUMS
```

`dist/`, `.work/`, and `.research/` are local build/research directories and are excluded from Git.

### Flash the ARM64 image

The ARM64 image targets the HiHope DAYU200/RK3568 board. See [RK3568 flashing instructions](docs/FLASHING.md) for package verification, RKDevTool steps, rollback, and the local-Agent handoff prompt. The RK3568 image must not be flashed to a Teclast P40HD/T606 device; T606 support requires a separate device tree, kernel, bootloader, and hardware validation effort.

## Apply launcher changes to an existing source tree

```bash
bash scripts/apply-overlay.sh /path/to/openharmony/source
```

Apply the hardware compatibility patches to an existing source tree, then rebuild and install the standalone launcher HAP:

```bash
bash scripts/apply-overlay.sh /path/to/openharmony/source
WORK_ROOT=/path/to/work-root bash scripts/build-launcher-hap.sh
```

`build-launcher-hap.sh` requires the pinned x86/ARM source trees and the API 11 SDK under the selected `WORK_ROOT`. The source of truth for the installed launcher is:

```text
desktop/standalone-launcher/pad_launcher/src/main/ets/pages/EntryView.ets
desktop/standalone-launcher/pad_launcher/src/main/ets/services/DesktopServices.ts
desktop/standalone-launcher/pad_launcher/src/main/ets/MainAbility/MainAbility.ts
```

`scripts/build-launcher-hap.sh` builds and signs this standalone HAP, then installs it as `applications/standard/hap/Launcher.hap` in both source trees. The older `desktop/launcher-overlay` tree is retained only as a reference overlay.

## Verification

Run the repository checks before building or publishing:

```bash
python3 tests/check_project.py -v
```

These checks cover pinned manifests, required service calls, capsule persistence hooks, standalone launcher argument order, local API-key handling, voice/audio lifecycle guards, shell syntax, ArkUI delimiter balance, asset presence, and exclusion of proprietary payload types. They are static checks and do not replace on-device runtime testing.

Before release, verify:

1. The x86 image boots in QEMU/OVMF or on real hardware.
2. The desktop renders and applications launch.
3. Scheduler task restoration and termination work with real missions.
4. Flash capsules survive a launcher restart.
5. ARM images build successfully; hardware behavior is verified separately on a DAYU200/RK3568 board.

## Contributing and security

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Do not submit proprietary firmware, Smartisan OS applications, credentials, build outputs, or downloaded source trees. Report security issues privately to the repository maintainer rather than opening a public issue with exploit details.

## License

Original project code is provided under Apache-2.0. Third-party source and brand materials retain their respective licenses and ownership; the repository-wide license does not grant rights to the Smartisan mark or wallpaper.
