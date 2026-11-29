#!/usr/bin/env python3
import json
import sys
from pathlib import Path

X264_ENTRY = {
    "name": "x264:libx264_shared",
    "so_file_name": "libx264.so.165",
    "path": "//third_party/x264:libx264_shared",
    "headers": ["//third_party/x264/"],
}


def patch(root: Path) -> None:
    rules = root / "developtools/integration_verification/tools/deps_guard/rules_checker/../rules/ChipsetSDK"
    for filename in ("chipsetsdk_info.json", "chipsetsdk_indirect.json"):
        path = rules / filename
        data = json.loads(path.read_text(encoding="utf-8"))
        if any(entry.get("path") == X264_ENTRY["path"] for entry in data):
            continue
        data.append(dict(X264_ENTRY))
        path.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"CHIPSET_SDK_X264_READY {path}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: patch-chipset-sdk.py SOURCE_ROOT")
    patch(Path(sys.argv[1]))
