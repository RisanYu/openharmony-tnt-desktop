#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="${1:-$ROOT/.work/qemu-x86/desktop.png}"
QMP_SOCKET="${QMP_SOCKET:-${WORK_ROOT:-$ROOT/.work}/qemu-x86/qmp.sock}"

python3 - "$QMP_SOCKET" "$OUTPUT" <<'PY'
import json
from pathlib import Path
import socket
import sys

socket_path = Path(sys.argv[1])
output = Path(sys.argv[2]).resolve()
if not socket_path.exists():
    raise SystemExit(f"QEMU is not running: {socket_path}")
output.parent.mkdir(parents=True, exist_ok=True)

with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
    sock.connect(str(socket_path))
    stream = sock.makefile("rwb", buffering=0)

    def read_message():
        while True:
            line = stream.readline()
            if not line:
                raise SystemExit("QEMU closed the QMP connection")
            message = json.loads(line)
            if "return" in message or "error" in message:
                return message

    greeting = json.loads(stream.readline())
    if "QMP" not in greeting:
        raise SystemExit("Invalid QEMU QMP greeting")
    stream.write(b'{"execute":"qmp_capabilities"}\n')
    response = read_message()
    if "error" in response:
        raise SystemExit(response["error"])

    capture = output.with_suffix(".ppm") if output.suffix.lower() == ".png" else output
    command = {"execute": "screendump", "arguments": {"filename": str(capture)}}
    stream.write(json.dumps(command).encode("utf-8") + b"\n")
    response = read_message()
    if "error" in response:
        raise SystemExit(response["error"])

if capture != output:
    try:
        from PIL import Image
    except ImportError as error:
        raise SystemExit("PNG capture requires python3-pil") from error
    with Image.open(capture) as image:
        image.save(output, "PNG")
    capture.unlink()

print(output)
PY
