#!/usr/bin/env python3
"""Makes the icon of the Windows program from docs/icon.svg. It needs rsvg-convert. Only for when the drawing changes."""
import pathlib, struct, subprocess

ROOT = pathlib.Path(__file__).parent.parent
# What Windows asks for between 100 and 250 per cent, from the title of a window to the desktop.
SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]


def draw(size):
    return subprocess.run(["rsvg-convert", "-w", str(size), ROOT / "docs/icon.svg"], check=True, capture_output=True).stdout


pictures = [draw(size) for size in SIZES]
entries, offset = b"", 6 + 16 * len(SIZES)
for size, picture in zip(SIZES, pictures):
    side = size % 256  # 256 is written as 0
    entries += struct.pack("<BBBBHHII", side, side, 0, 0, 1, 32, len(picture), offset)
    offset += len(picture)
icon = struct.pack("<HHH", 0, 1, len(SIZES)) + entries + b"".join(pictures)
(ROOT / "apps/client/windows/runner/allsorts.ico").write_bytes(icon)
