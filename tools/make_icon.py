"""Generates TelloVR/Assets.xcassets/AppIcon.appiconset/icon-1024.png (stdlib only).

A simple dark icon with two "VR lens" circles and a small drone cross between them.
Run:  py tools\\make_icon.py
"""
import math
import os
import struct
import zlib

SIZE = 1024
OUT = os.path.join(os.path.dirname(__file__), "..", "TelloVR", "Assets.xcassets",
                   "AppIcon.appiconset", "icon-1024.png")


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def pixel(x, y):
    # Background: vertical gradient navy -> teal.
    t = y / (SIZE - 1)
    col = lerp((12, 18, 40), (10, 70, 90), t)
    # Two lenses.
    for cx in (305, 719):
        cy = 610
        d = math.hypot(x - cx, y - cy)
        if d < 160:
            inner = lerp((120, 230, 255), (20, 120, 200), d / 160)
            col = inner
        elif d < 182:
            col = (235, 245, 255)
    # Headset bridge between the lenses.
    if 590 < y < 630 and 485 < x < 539:
        col = (235, 245, 255)
    # Little drone "X" at top centre.
    dx, dy = x - 512, y - 250
    if abs(abs(dx) - abs(dy)) < 14 and abs(dx) < 90:
        col = (255, 255, 255)
    for px, py in ((-90, -90), (90, -90), (-90, 90), (90, 90)):
        if math.hypot(dx - px, dy - py) < 34:
            col = (255, 255, 255)
    return col


def main():
    rows = []
    for y in range(SIZE):
        row = bytearray([0])  # filter type 0
        for x in range(SIZE):
            row.extend(pixel(x, y))
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))  # RGB, no alpha
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as f:
        f.write(png)
    print("wrote", os.path.abspath(OUT))


if __name__ == "__main__":
    main()
