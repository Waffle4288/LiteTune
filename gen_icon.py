# Draws the LiteTune app icon (1024x1024 PNG) with only the Python standard library.
import struct, sys, zlib

S = 1024
BARS = [(300, 560), (440, 420), (580, 300)]  # (left x, top y); bars are 100 wide, end at y=760
DOT = (760, 660, 40)

def pixel(x, y):
    for bx, top in BARS:
        cx, r = bx + 50, 50
        if bx <= x < bx + 100 and top + r <= y <= 760 - r:
            return (255, 255, 255)
        for cy in (top + r, 760 - r):
            if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                return (255, 255, 255)
    dx, dy, dr = DOT
    if (x - dx) ** 2 + (y - dy) ** 2 <= dr * dr:
        return (255, 210, 120)
    t = y / S
    return (int(70 + 60 * t), int(30 + 10 * t), int(140 - 60 * t))

rows = bytearray()
for y in range(S):
    rows.append(0)
    for x in range(S):
        rows.extend(pixel(x, y))

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0)) \
    + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b"")
with open(sys.argv[1], "wb") as f:
    f.write(png)
