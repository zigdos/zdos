#!/usr/bin/env python3
# ico2png.py ICON.ico OUT.png [SIZE]: a program's icon as a PNG for a
# shortcut's Icon= (ports' build.sh). The entry nearest SIZE (64) from
# above, else the largest; PNG entries as they are, DIB ones (1-32
# bits, AND mask) decoded. A .png is copied.
import struct
import sys
import zlib


def png(w, h, rgba):
    def chunk(kind, data):
        c = struct.pack(">I", len(data)) + kind + data
        return c + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    rows = b"".join(b"\0" + rgba[y * w * 4:(y + 1) * w * 4] for y in range(h))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def dib(d):
    size, w, h2, _, bpp = struct.unpack("<IiiHH", d[:16])
    h = h2 // 2
    colors = struct.unpack("<I", d[32:36])[0] or (1 << bpp if bpp <= 8 else 0)
    pal = d[size:size + 4 * colors]
    pix = size + 4 * colors
    stride = ((w * bpp + 31) // 32) * 4
    mstride = ((w + 31) // 32) * 4
    mask = pix + stride * h
    out = bytearray(w * h * 4)
    alpha = bpp == 32 and any(d[pix + 3 + 4 * i] for i in range(w * h))
    for y in range(h):
        row = pix + (h - 1 - y) * stride
        mrow = mask + (h - 1 - y) * mstride
        for x in range(w):
            if bpp == 32:
                b, g, r, a = d[row + 4 * x:row + 4 * x + 4]
            elif bpp == 24:
                b, g, r = d[row + 3 * x:row + 3 * x + 3]
                a = 255
            else:
                bit = x * bpp
                i = (d[row + bit // 8] >> (8 - bpp - bit % 8)) & ((1 << bpp) - 1)
                b, g, r = pal[4 * i:4 * i + 3]
                a = 255
            if not alpha and mrow + x // 8 < len(d) and d[mrow + x // 8] & (0x80 >> (x % 8)):
                a = 0
            out[4 * (y * w + x):4 * (y * w + x) + 4] = bytes((r, g, b, a))
    return png(w, h, bytes(out))


def main():
    src, dst = sys.argv[1], sys.argv[2]
    want = int(sys.argv[3]) if len(sys.argv) > 3 else 64
    d = open(src, "rb").read()
    if d[:4] == b"\x89PNG":
        open(dst, "wb").write(d)
        return
    n = struct.unpack("<H", d[4:6])[0]
    entries = []
    for i in range(n):
        w, _, _, _, _, bpp, size, off = struct.unpack("<BBBBHHII", d[6 + 16 * i:22 + 16 * i])
        entries.append((w or 256, bpp, d[off:off + size]))
    # the smallest at least want (more colours first), else the largest:
    above = [e for e in entries if e[0] >= want]
    best = min(above, key=lambda e: (e[0], -e[1])) if above else max(entries, key=lambda e: (e[0], e[1]))
    data = best[2]
    open(dst, "wb").write(data if data[:4] == b"\x89PNG" else dib(data))


main()
