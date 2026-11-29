#!/usr/bin/env python3
import argparse
import binascii
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOCKET = Path(os.environ.get("WORK_ROOT", str(ROOT / ".work"))) / "qemu-x86/qmp.sock"


def ppm_to_png(source, output):
    data = Path(source).read_bytes()
    position = 0

    def token():
        nonlocal position
        while position < len(data):
            if data[position:position + 1] == b"#":
                position = data.index(b"\n", position) + 1
            elif data[position:position + 1].isspace():
                position += 1
            else:
                break
        start = position
        while position < len(data) and not data[position:position + 1].isspace():
            position += 1
        return data[start:position]

    if token() != b"P6":
        raise ValueError("Only binary P6 screenshots are supported")
    width = int(token())
    height = int(token())
    if int(token()) != 255:
        raise ValueError("Only 8-bit PPM screenshots are supported")
    while position < len(data) and data[position:position + 1].isspace():
        position += 1
    pixels = data[position:position + width * height * 3]
    if len(pixels) != width * height * 3:
        raise ValueError("Incomplete PPM screenshot")
    stride = width * 3
    scanlines = b"".join(b"\x00" + pixels[row * stride:(row + 1) * stride] for row in range(height))

    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", binascii.crc32(kind + payload) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(scanlines, 9))
    png += chunk(b"IEND", b"")
    Path(output).write_bytes(png)


class Qmp:
    def __init__(self, path, tcp=None):
        if tcp:
            host, port = tcp.rsplit(":", 1)
            self.sock = socket.create_connection((host, int(port)))
        else:
            self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            self.sock.connect(str(path))
        self.stream = self.sock.makefile("rwb", buffering=0)
        greeting = json.loads(self.stream.readline())
        if "QMP" not in greeting:
            raise RuntimeError("Invalid QMP greeting")
        self.execute("qmp_capabilities")

    def close(self):
        self.stream.close()
        self.sock.close()

    def execute(self, command, arguments=None):
        request = {"execute": command}
        if arguments:
            request["arguments"] = arguments
        self.stream.write(json.dumps(request).encode("utf-8") + b"\n")
        while True:
            line = self.stream.readline()
            if not line:
                raise RuntimeError("QEMU closed the QMP connection")
            message = json.loads(line)
            if "return" in message or "error" in message:
                if "error" in message:
                    raise RuntimeError(json.dumps(message["error"], ensure_ascii=False))
                return message["return"]

    def screenshot(self, output):
        output = Path(output).resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        capture = output.with_suffix(".ppm") if output.suffix.lower() == ".png" else output
        self.execute("screendump", {"filename": str(capture)})
        if capture != output:
            ppm_to_png(capture, output)
            capture.unlink()
        return output

    def click(self, x, y, width, height):
        scaled_x = round(x * 32767 / max(1, width - 1))
        scaled_y = round(y * 32767 / max(1, height - 1))
        self.execute("input-send-event", {"events": [
            {"type": "abs", "data": {"axis": "x", "value": scaled_x}},
            {"type": "abs", "data": {"axis": "y", "value": scaled_y}},
        ]})
        time.sleep(0.05)
        self.execute("input-send-event", {"events": [
            {"type": "btn", "data": {"button": "left", "down": True}},
        ]})
        time.sleep(0.05)
        self.execute("input-send-event", {"events": [
            {"type": "btn", "data": {"button": "left", "down": False}},
        ]})


ASCII_KEYS = {
    " ": ("spc", False), "!": ("exclam", True), '"': ("quotedbl", True),
    "#": ("numbersign", True), "$": ("dollar", True), "%": ("percent", True),
    "&": ("ampersand", True), "'": ("apostrophe", False), "(": ("parenleft", True),
    ")": ("parenright", True), "*": ("asterisk", True), "+": ("plus", True),
    ",": ("comma", False), "-": ("minus", False), ".": ("dot", False),
    "/": ("slash", False), ":": ("colon", True), ";": ("semicolon", False),
    "<": ("less", True), "=": ("equal", False), ">": ("greater", True),
    "?": ("question", True), "@": ("at", True), "[": ("bracketleft", False),
    "\\": ("backslash", False), "]": ("bracketright", False), "^": ("asciicircum", True),
    "_": ("underscore", False), "`": ("grave", False), "{": ("braceleft", True),
    "|": ("bar", True), "}": ("braceright", True), "~": ("asciitilde", True),
    "\n": ("ret", False), "\r": ("ret", False), "\t": ("tab", False),
}


def keycode(char):
    if len(char) != 1:
        raise ValueError(f"Expected one character for QEMU key injection: {char!r}")
    if char.isascii() and char.isalnum():
        return char.lower(), char.isupper()
    if char in ASCII_KEYS:
        return ASCII_KEYS[char]
    raise ValueError(f"Unsupported character for QEMU key injection: {char!r}")


def type_text(qmp, text):
    mapped = [keycode(char) for char in text]
    for code, shifted in mapped:
        keys = [{"type": "qcode", "data": "shift"}] if shifted else []
        keys.append({"type": "qcode", "data": code})
        qmp.execute("send-key", {"keys": keys, "hold-time": 20})
        time.sleep(0.02)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", default=str(DEFAULT_SOCKET))
    parser.add_argument("--tcp", help="TCP QMP endpoint in host:port form")
    subparsers = parser.add_subparsers(dest="command", required=True)
    screenshot = subparsers.add_parser("screenshot")
    screenshot.add_argument("output")
    click = subparsers.add_parser("click")
    click.add_argument("x", type=int)
    click.add_argument("y", type=int)
    click.add_argument("width", type=int)
    click.add_argument("height", type=int)
    text = subparsers.add_parser("text")
    text.add_argument("value")
    key = subparsers.add_parser("key")
    key.add_argument("keys", nargs="+")
    subparsers.add_parser("reset")
    record = subparsers.add_parser("record")
    record.add_argument("output")
    record.add_argument("--duration", type=float, default=10)
    record.add_argument("--fps", type=int, default=10)
    subparsers.add_parser("quit")
    subparsers.add_parser("status")
    args = parser.parse_args()

    qmp = Qmp(Path(args.socket), args.tcp)
    try:
        if args.command == "screenshot":
            print(qmp.screenshot(args.output))
        elif args.command == "click":
            qmp.click(args.x, args.y, args.width, args.height)
        elif args.command == "text":
            type_text(qmp, args.value)
        elif args.command == "key":
            qmp.execute("send-key", {
                "keys": [{"type": "qcode", "data": value} for value in args.keys],
                "hold-time": 50,
            })
        elif args.command == "reset":
            qmp.execute("system_reset")
        elif args.command == "record":
            if args.duration <= 0 or args.fps <= 0:
                raise ValueError("Record duration and fps must be positive")
            output = Path(args.output).resolve()
            output.parent.mkdir(parents=True, exist_ok=True)
            frame_root = Path(os.environ.get("WORK_ROOT", str(output.parent))) / "qemu-x86"
            frame_root.mkdir(parents=True, exist_ok=True)
            frame_count = round(args.duration * args.fps)
            if frame_count < 1:
                raise ValueError("Record duration and fps produce no frames")
            with tempfile.TemporaryDirectory(prefix=".qemu-record-", dir=frame_root) as directory:
                frames = Path(directory)
                started = time.monotonic()
                for index in range(frame_count):
                    deadline = started + index / args.fps
                    delay = deadline - time.monotonic()
                    if delay > 0:
                        time.sleep(delay)
                    qmp.screenshot(frames / f"frame_{index:06d}.ppm")
                subprocess.run([
                    "ffmpeg", "-y", "-loglevel", "error",
                    "-framerate", str(args.fps), "-i", str(frames / "frame_%06d.ppm"),
                    "-vf", "fps=25", "-c:v", "libx264", "-preset", "medium",
                    "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
                    str(output),
                ], check=True)
            print(output)
        elif args.command == "quit":
            qmp.execute("quit")
        elif args.command == "status":
            print(json.dumps(qmp.execute("query-status"), ensure_ascii=False))
    finally:
        qmp.close()


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
