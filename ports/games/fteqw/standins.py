#!/usr/bin/env python3
# standins.py CSTRIKE OUT: files Counter-Strike takes from Half-Life,
# which its installer doesn't have, drawn anew: OUT/halflife.wad (the
# textures the maps miss, by their names), the menu's pictures, the
# sprites (blood, glows, smoke), and broken-off pieces; in CSTRIKE the
# names of fonts the packages have, and the menu texts it lacks
import glob
import os
import random
import re
import struct
import sys
import zlib

TILE = 128


def noise(seed, octaves):
    """TILE x TILE values around 0, seamless: octaves (cells, height)"""
    rnd = random.Random(seed)
    out = [0.0] * (TILE * TILE)
    for cells, height in octaves:
        grid = [[rnd.uniform(-height, height) for _ in range(cells)] for _ in range(cells)]
        at = []
        for i in range(TILE):
            f = i * cells / TILE
            k = int(f)
            t = f - k
            at.append((k, (k + 1) % cells, t * t * (3 - 2 * t)))
        for y, (y0, y1, ty) in enumerate(at):
            a, b = grid[y0], grid[y1]
            row = [a[i] + (b[i] - a[i]) * ty for i in range(cells)]
            for x, (x0, x1, tx) in enumerate(at):
                out[y * TILE + x] += row[x0] + (row[x1] - row[x0]) * tx
    return out


NOISES = {
    "rough": noise(1, [(8, 9), (32, 9), (128, 14)]),
    "fine": noise(2, [(8, 5), (64, 5), (128, 5)]),
    "flat": noise(3, [(4, 5), (128, 3)]),
    "rock": noise(4, [(4, 26), (8, 20), (16, 14), (64, 10)]),
}


class Picture:
    """(color, shade 0-255) per pixel"""

    def __init__(self, w, h, color, kind="fine", base=150):
        self.w, self.h = w, h
        self.colors = [color]
        n = NOISES[kind]
        self.px = [[(0, base + n[(y % TILE) * TILE + x % TILE]) for x in range(w)] for y in range(h)]

    def color(self, c):
        if c not in self.colors:
            self.colors.append(c)
        return self.colors.index(c)

    def shade(self, x0, y0, x1, y1, by):
        for y in range(max(0, y0), min(self.h, y1)):
            row = self.px[y]
            for x in range(max(0, x0), min(self.w, x1)):
                row[x] = (row[x][0], row[x][1] + by)

    def fill(self, x0, y0, x1, y1, color, value):
        c = self.color(color)
        for y in range(max(0, y0), min(self.h, y1)):
            for x in range(max(0, x0), min(self.w, x1)):
                self.px[y][x] = (c, value)

    def raised(self, x0, y0, x1, y1, by=35):
        self.shade(x0, y0, x1, y0 + 1, by)
        self.shade(x0, y0, x0 + 1, y1, by)
        self.shade(x0, y1 - 1, x1, y1, -by)
        self.shade(x1 - 1, y0, x1, y1, -by)

    def grid(self, dx, dy):
        for y in range(0, self.h, dy):
            for x in range(0, self.w, dx):
                self.raised(x, y, min(x + dx, self.w), min(y + dy, self.h), 22)

    def frame(self, n):
        self.shade(0, 0, self.w, n, 22)
        self.shade(0, self.h - n, self.w, self.h, 22)
        self.shade(0, n, n, self.h - n, 22)
        self.shade(self.w - n, n, self.w, self.h - n, 22)
        self.raised(0, 0, self.w, self.h)
        self.raised(n, n, self.w - n, self.h - n, -35)


GRAY, STEEL, DARK = (150, 150, 146), (128, 138, 146), (92, 96, 100)
WOOD, CARD, RUST = (160, 122, 78), (176, 146, 104), (140, 96, 70)
GREEN, BLUE, RED = (104, 118, 84), (92, 112, 142), (150, 70, 58)
SAND, BRICK, GRASS = (182, 160, 118), (142, 96, 78), (92, 112, 62)
CREAM, WHITE, BLACK = (184, 176, 154), (236, 236, 226), (40, 42, 46)
YELLOW, WATER = (220, 184, 60), (70, 106, 122)


def crate(w, h, color, planks):
    p = Picture(w, h, color)
    if planks:
        for x in range(0, w, 12):
            p.shade(x, 0, x + 1, h, -45)
    n = max(3, min(w, h) // 10)
    p.frame(n)
    if planks and min(w, h) >= 48:
        for y in range(n, h - n):
            x = n + (y - n) * (w - 2 * n) // (h - 2 * n)
            p.shade(max(n, x - 4), y, min(w - n, x + 4), y + 1, 25)
    return p


def panel(w, h, color, lit=False):
    """A machine: a face with screens and buttons"""
    p = Picture(w, h, color)
    p.raised(0, 0, w, h)
    if w < 24 or h < 24:
        return p
    p.fill(w // 8, h // 8, w - w // 8, h // 2, BLACK if not lit else (70, 150, 110), 150)
    p.raised(w // 8, h // 8, w - w // 8, h // 2, -30)
    rnd = random.Random(w * 1000 + h)
    for y in range(h // 2 + 5, h - 5, 8):
        for x in range(w // 8, w - w // 8 - 3, 8):
            p.fill(x, y, x + 4, y + 3, rnd.choice((DARK, DARK, RED, YELLOW, GREEN)), 170)
    return p


def door(w, h, color):
    p = Picture(w, h, color)
    n = max(2, w // 8)
    p.raised(0, 0, w, h)
    if w >= 32:
        p.raised(n, h // 12, w - n, h // 2 - 2, -28)
        p.raised(n, h // 2 + 2, w - n, h - h // 12, -28)
        p.fill(w - n + 1, h // 2 - 3, w - 2, h // 2 + 3, YELLOW, 150)
    return p


def lamp(w, h, on, color=WHITE):
    p = Picture(w, h, color, "flat", 235 if on else 105)
    p.raised(0, 0, w, h, -60)
    return p


def brick(w, h, color, bw=16, bh=8):
    p = Picture(w, h, color, "rough")
    for k, y in enumerate(range(0, h, bh)):
        p.shade(0, y, w, y + 1, -35)
        for x in range((k % 2) * bw // 2, w, bw):
            p.shade(x, y, x + 1, y + bh, -35)
    return p


def stripes(w, h):
    p = Picture(w, h, YELLOW, "fine", 200)
    c = p.color(BLACK)
    for y in range(h):
        for x in range(w):
            if (x + y) % 32 < 16:
                p.px[y][x] = (c, 130)
    return p


# Holes: a list of functions x, y -> solid
def holes(name, w, h):
    if "ladder" in name or "rungs" in name:
        rung = 16
        return lambda x, y: x < 3 or x >= w - 3 or y % rung < 3
    if "net" in name or "fence" in name:
        return lambda x, y: (x + y) % 8 == 0 or (x - y) % 8 == 0 or y < 2 or (x % 128) < 2
    if "grate" in name or "flr" in name or "vnt" in name:
        return lambda x, y: x % 8 < 2 or y % 8 < 2
    if "rail" in name:
        return lambda x, y: y < 3 or h // 2 <= y < h // 2 + 2 or x % 32 < 3
    if "bars" in name or "gate" in name:
        return lambda x, y: x % 12 < 3 or y < 3 or y >= h - 3
    if "razor" in name:
        return lambda x, y: abs((x % 16) - 8) + abs((y % 16) - 8) in (6, 7)
    if "vine" in name:
        n = NOISES["rock"]
        return lambda x, y: n[(y % TILE) * TILE + x % TILE] > 6
    if "tension" in name:
        return lambda x, y: x % 32 < 3 or y % 32 < 3 or x * h // w == y
    return lambda x, y: x < 4 or y < 4 or x >= w - 4 or y >= h - 4


def draw(full, w, h):
    m = re.match(r"([+-][0-9a-z])?([~{!]?)(.*)", full)
    turn, sort, name = m.group(1) or "", m.group(2), m.group(3)
    has = lambda *words: any(x in name for x in words)
    if sort == "!":
        return Picture(w, h, GREEN if "green" in name else WATER, "rock", 130)
    if sort == "{":
        return Picture(w, h, GRASS if "vine" in name else RUST if "rust" in name else STEEL, "fine")
    if name in ("black", "white"):
        return Picture(w, h, (150, 150, 150), "flat", 5 if name == "black" else 250)
    if name in ("red", "yellow"):
        return Picture(w, h, RED if name == "red" else YELLOW, "flat", 200)
    if has("spotred", "emerglight"):
        return lamp(w, h, True, (230, 80, 60))
    if has("spotyellow"):
        return lamp(w, h, True, (240, 210, 90))
    if has("light", "lgt", "_lt1", "lght", "flatbed_lite", "sky", "white", "sunbeam", "laser") and not has("lgtbrd"):
        return lamp(w, h, not turn.startswith("+a"))
    if has("glassbrick"):
        return brick(w, h, (150, 180, 180), 16, 16)
    if has("glass"):
        c = GREEN if "green" in name else (110, 140, 180) if "blue" in name else (160, 180, 184)
        return Picture(w, h, c, "flat", 175)
    if has("cardbox", "box_", "bx"):
        return crate(w, h, CARD, False)
    if has("xcrate", "out_box"):
        return crate(w, h, GREEN, False)
    if has("crate"):
        k = re.search(r"crate(\d+)", name)
        metal = k and int(k.group(1)) in (5, 6, 7, 21, 22, 23) or "c3a1" in name or "c1a1" in name
        return crate(w, h, STEEL if metal else WOOD, not metal)
    if has("stripes", "bumper"):
        return stripes(w, h)
    if has("exit"):
        p = Picture(w, h, (60, 130, 80), "flat", 170)
        p.raised(0, 0, w, h)
        return p
    if has("sign", "poster", "picture", "map", "paper", "targt", "clock"):
        p = Picture(w, h, CREAM, "flat", 200)
        for y in range(5, h - 4, 6):
            p.shade(5, y, w - 5 - (y * 7) % max(1, w // 3), y + 2, -90)
        p.raised(0, 0, w, h, -60)
        return p
    if has("comp", "cmp", "crt", "mon", "scrn", "gad", "pnl", "pan", "gdp", "button", "swch", "status", "key", "generic100", "skr", "glu", "pow", "elev_"):
        return panel(w, h, CREAM if "fift" in name else DARK, turn[:1] == "+" or sort == "~" or has("crt", "mon"))
    if has("dr1", "dr2", "dr3", "dr4", "dr5", "dr8", "dr9", "_dr", "door", "secdr", "firedr", "ventdr", "drtemp"):
        return door(w, h, WOOD if "fift" in name else GREEN if has("babtech", "out") else STEEL)
    if has("bks", "book", "file", "case"):
        p = Picture(w, h, WOOD)
        for x in range(0, w, 4):
            p.fill(x, 2, x + 3, h - 2, random.Random(x).choice((RED, BLUE, GREEN, CREAM, DARK)), 140)
        return p
    if name == "rope":
        return Picture(w, h, WOOD, "rough")
    if has("cch", "seat", "canvas", "stch"):
        return Picture(w, h, GREEN if "canvas" in name else RED, "rough", 135)
    if has("tire", "tread", "trak", "tanktr"):
        p = Picture(w, h, BLACK, "rough", 130)
        for x in range(0, w, 6):
            p.shade(x, 0, x + 2, h, 30)
        return p
    if has("trk", "flatbed", "tank", "brdly", "train", "rocket", "tnk", "barrel", "tankrear"):
        p = Picture(w, h, WHITE if "rocket" in name else GREEN)
        p.raised(0, 0, w, h)
        for x in range(24, w - 8, 48):
            p.shade(x, 0, x + 1, h, -30)
        return p
    if has("dsk", "table", "wood", "cab", "brd", "drwr") and not has("drkmt"):
        p = Picture(w, h, WOOD if not has("tnnl", "c2a4", "babtech") else STEEL, "fine")
        for y in range(0, h, 16):
            p.shade(0, y, w, y + 1, -30)
        return p
    if has("grss"):
        return Picture(w, h, GRASS, "rough", 140)
    if has("dirt", "grnd", "snd", "gravel"):
        return Picture(w, h, SAND, "rough", 145)
    if has("_rk", "_rck"):
        return Picture(w, h, (142, 124, 100), "rock", 135)
    if has("pav"):
        return Picture(w, h, (110, 110, 108), "rough", 125)
    if has("flr", "floor", "_f0", "lino", "f02", "f03", "stp", "stair", "trd", "helpad", "ceil", "ciel", "c1a4_c1c", "_c1", "_c5"):
        soft = has("fift", "ceil", "ciel", "lino", "babtech", "lab")
        p = Picture(w, h, CREAM if soft else DARK if has("drkmt", "elev", "duct") else GRAY, "fine" if soft else "rough", 145)
        p.grid(32 if w >= 64 else w, 32 if h >= 64 else h)
        return p
    if has("duct", "metal", "steel", "drkmt", "elev", "silo", "galv", "dmp", "freezer", "trim", "chrome", "bord", "vent", "pipe", "gear", "conv", "gar", "lift", "generic", "lab10", "genlocker", "recharged", "axle", "vat"):
        p = Picture(w, h, GREEN if "dmp" in name else DARK if "drkmt" in name else STEEL)
        p.grid(64 if w > 64 else w, 64 if h > 64 else h)
        return p
    if has("out_w", "basewall"):
        return brick(w, h, BRICK if has("w1", "w4", "wall3", "wall7") else SAND)
    if has("tnnl", "crete", "con1", "c1a", "c2a", "c3a", "ca1x", "out_post"):
        p = Picture(w, h, GRAY, "rough", 140)
        if w >= 96 and h >= 96:
            p.grid(w, 64)
        return p
    if has("fift"):
        p = Picture(w, h, (150, 166, 150), "fine", 160)
        if h >= 128:
            p.shade(0, h - 40, w, h - 38, -50)
            p.shade(0, h - 38, w, h, -30)
        return p
    if has("lab", "base", "babtech"):
        p = Picture(w, h, BLUE if "blu" in name else CREAM, "fine", 160)
        if h >= 128:
            p.shade(0, h // 2, w, h // 2 + 6, -35)
        return p
    return Picture(w, h, GRAY)


def miptex(full, w, h):
    p = draw(full, w, h)
    clear = holes(full, w, h) if full.startswith("{") else None
    # each color's shades, 8 apart; 255 the holes' blue:
    steps = max(1, min(32, 255 // len(p.colors)))
    pal = bytearray(768)
    for c, rgb in enumerate(p.colors[:255]):
        for s in range(steps):
            v = (s + 0.5) / steps * 256 / 150
            for k in range(3):
                pal[(c * steps + s) * 3 + k] = min(255, int(rgb[k] * v))
    pal[765:768] = b"\0\0\xff"
    rows = []
    for y, row in enumerate(p.px):
        out = bytearray(w)
        for x, (c, v) in enumerate(row):
            if clear and not clear(x, y):
                out[x] = 255
            else:
                out[x] = c * steps + max(0, min(steps - 1, int(v * steps / 256)))
        rows.append(bytes(out))
    data, at, offsets = b"", 40, []
    for level in range(4):
        n = 1 << level
        part = b"".join(r[::n] for r in rows[::n])
        offsets.append(at)
        at += len(part)
        data += part
    head = struct.pack("<16sII4I", full.encode("latin1"), w, h, *offsets)
    body = head + data + struct.pack("<H", 256) + pal
    return body + b"\0" * (-len(body) % 4)


def lump(data, i):
    at, n = struct.unpack_from("<II", data, 4 + 8 * i)
    return data[at : at + n]


def read_wad(path):
    """name -> its texture's bytes"""
    d = open(path, "rb").read()
    n, at = struct.unpack_from("<II", d, 4)
    out = {}
    for k in range(n):
        p, size = struct.unpack_from("<II", d, at + k * 32)
        name = d[at + k * 32 + 16 : at + k * 32 + 32].split(b"\0")[0].lower().decode("latin1")
        out[name] = d[p : p + size]
    return out


def missing(folder):
    """name -> w, h, bytes: the textures that a map has in none of the
    WADs it names; the bytes from another map's WAD, or None"""
    wads, want = {}, {}
    for path in sorted(glob.glob(folder + "/*")):
        if path.lower().endswith(".wad"):
            wads[os.path.basename(path).lower()] = read_wad(path)
    for path in sorted(glob.glob(folder + "/maps/*.bsp")):
        d = open(path, "rb").read()
        at, n = struct.unpack_from("<II", d, 4)
        named = re.search(r'"wad"\s+"([^"]*)"', d[at : at + n].decode("latin1"))
        named = re.split(r"[;\\/]", named.group(1).lower()) if named else []
        t = lump(d, 2)
        for k in range(struct.unpack_from("<I", t)[0]):
            at = struct.unpack_from("<i", t, 4 + 4 * k)[0]
            if at < 0:
                continue
            name, w, h, inside = struct.unpack_from("<16sIII", t, at)
            name = name.split(b"\0")[0].lower().decode("latin1")
            if inside or not name or not (0 < w <= 1024 and 0 < h <= 1024):
                continue
            if any(name in wads.get(x, ()) for x in named):
                continue
            found = [x[name] for x in wads.values() if name in x]
            same = [x for x in found if struct.unpack_from("<II", x, 16) == (w, h)]
            want[name] = (w, h, same[0] if same else None)
    return want


def write_wad(path, textures):
    parts, table, at = [], b"", 12
    for name, (w, h, copy) in sorted(textures.items()):
        t = copy or miptex(name, w, h)
        t += b"\0" * (-len(t) % 4)
        table += struct.pack("<IIIBBH16s", at, len(t), len(t), 0x43, 0, 0, name.encode("latin1"))
        parts.append(t)
        at += len(t)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"WAD3", len(parts), at) + b"".join(parts) + table)


ADDITIVE, ALPHA, HOLES = 1, 2, 3


def ramp(*colors):
    """256 colors from the first to the last"""
    out = bytearray()
    for i in range(256):
        f = i / 255 * (len(colors) - 1)
        k = min(int(f), len(colors) - 2)
        out += bytes(int(a + (b - a) * (f - k)) for a, b in zip(colors[k], colors[k + 1]))
    return bytes(out)


def write_sprite(path, kind, palette, frames):
    """frames: (w, h, level); level(x, y) -> 0 ... 1, x and y -1 ... 1"""
    w, h = max(f[0] for f in frames), max(f[1] for f in frames)
    out = struct.pack("<4s3if3ifi", b"IDSP", 2, 2, kind, (w * w + h * h) ** 0.5 / 2, w, h, len(frames), 0, 1)
    out += struct.pack("<h", 256) + palette
    for fw, fh, level in frames:
        out += struct.pack("<5i", 0, -(fw // 2), fh // 2, fw, fh)
        out += bytes(
            max(0, min(255, int(255 * level((x + 0.5) * 2 / fw - 1, (y + 0.5) * 2 / fh - 1))))
            for y in range(fh)
            for x in range(fw)
        )
    with open(path, "wb") as f:
        f.write(out)


def cloud(x, y, move=0):
    """-1 ... 1"""
    n = NOISES["rock"]
    return n[(int(y * 40 + 64 + move) % TILE) * TILE + int(x * 40 + 64) % TILE] / 40


def glow(x, y):
    return max(0, 1 - (x * x + y * y) ** 0.5) ** 2


def star(x, y):
    return min(1, glow(x, y) + 0.5 * max(0, 1 - abs(x) * 12) * max(0, 1 - abs(y)) + 0.5 * max(0, 1 - abs(y) * 12) * max(0, 1 - abs(x)))


def drops(count, seed, spread, size):
    """Round drops around the middle"""
    rnd = random.Random(seed)
    spots = [(rnd.gauss(0, spread), rnd.gauss(0, spread), rnd.uniform(size / 3, size)) for _ in range(count)]
    return lambda x, y: min(1, max(max(0, (r - ((x - a) ** 2 + (y - b) ** 2) ** 0.5) * 9 + 0.3) for a, b, r in spots) if abs(x) < 0.97 > abs(y) else 0)


def spray(t):
    """t: 0 ... 1 of the splash"""
    level = drops(26, 5, 0.08 + 0.32 * t, 0.26 - 0.12 * t)
    return lambda x, y: level(x, y) * (1 - t * 0.6)


def puff(t):
    return lambda x, y: min(1, max(0, (0.4 + 0.5 * t - (x * x + y * y) ** 0.5) * 2 + cloud(x, y, -t * 30) * 0.7)) * (1 - t)


def flames(t):
    return lambda x, y: min(1, max(0, 0.8 * (1 - abs(x)) + y - 0.3 + cloud(x, y, t * TILE) * 0.9))


def pain(side):
    """An arc open to the picture's middle: 0 top, then clockwise"""

    def level(x, y):
        a, b = ((x, y), (y, -x), (x, -y), (y, x))[side]
        return max(0, 1 - a * a) * max(0, 1 - abs(b - a * a * 0.6 + 0.2) * 1.6)

    return level


def crosses(x, y):
    """24 pixels each, 5 in a row"""
    a, b = int((x + 1) * 64) % 24 - 11.5, int((y + 1) * 64) % 24 - 11.5
    on = (abs(a) < 1 and 3 < abs(b) < 9) or (abs(b) < 1 and 3 < abs(a) < 9)
    return 0.5 if on else 1


def piece(seed, long=1.0, thin=1.0):
    """A broken-off piece: a crooked shape lighter at its top left"""
    rnd = random.Random(seed)
    corners = [rnd.uniform(0.55, 0.95) for _ in range(6)]

    def level(x, y):
        x, y = x / long, y / thin
        for k, far in enumerate(corners):
            c, s = ((1, 0), (0.5, 0.87), (-0.5, 0.87), (-1, 0), (-0.5, -0.87), (0.5, -0.87))[k]
            if x * c + y * s > far * 0.87:
                return 1
        return min(0.98, max(0.05, 0.5 - 0.2 * (x + y) + cloud(x, y) * 0.25))

    return level


FIRE = ramp((0, 0, 0), (150, 30, 0), (255, 140, 20), (255, 250, 200))
SPRITES = {
    "blood": (ALPHA, ramp((255,) * 3, (255,) * 3), [(32, 32, drops(4, 1, 0.12, 0.6)), (32, 32, drops(4, 2, 0.12, 0.4))]),
    "bloodspray": (ALPHA, ramp((255,) * 3, (255,) * 3), [(96, 96, spray(k / 10)) for k in range(10)]),
    "640_pain": (
        ADDITIVE,
        ramp((0, 0, 0), (255, 30, 0)),
        [(128, 48, pain(0)), (48, 128, pain(1)), (128, 48, pain(2)), (48, 128, pain(3))],
    ),
    "crosshairs": (HOLES, ramp((0, 255, 0), (0, 255, 0)), [(128, 128, crosses)]),
    "bubble": (ADDITIVE, ramp((0, 0, 0), (170, 200, 220)), [(16, 16, lambda x, y: max(0, 1 - abs((x * x + y * y) ** 0.5 - 0.75) * 5))]),
    **{f"flare{k}": (ADDITIVE, ramp((0, 0, 0), (255, 250, 230)), [(64, 64, star)]) for k in (1, 2, 6)},
    **{f"glow0{k}": (ADDITIVE, ramp((0, 0, 0), (255, 250, 230)), [(64, 64, glow)]) for k in (1, 2, 3, 4)},
    "lgtning": (ADDITIVE, ramp((0, 0, 0), (255,) * 3), [(64, 64, lambda x, y: max(0, 1 - abs(x) * 1.5))]),
    "smoke": (ADDITIVE, ramp((0, 0, 0), (200,) * 3), [(64, 64, lambda x, y: max(0, 1 - abs(x)) * (0.6 + cloud(x, y) * 0.5))]),
    **{f"{n}": (ALPHA, ramp((170,) * 3, (170,) * 3), [(64, 64, puff(k / 12)) for k in range(12)]) for n in ("xsmoke1", "xssmke1")},
    "xffloor": (ADDITIVE, FIRE, [(64, 64, flames(k / 12)) for k in range(12)]),
    "xfireball3": (ADDITIVE, FIRE, [(64, 64, puff(k / 12)) for k in range(12)]),
}


def dark_light(c):
    return ramp([v // 3 for v in c], [min(255, v * 3 // 2) for v in c])


# name: color, w, h, the piece. The engine tells a sprite by its
# content, so these are flat pictures under the models' names
MODELS = {
    "shotgunshell": (RED, 6, 4, piece(1, 1, 0.8)),
    "can": (RED, 8, 12, piece(2)),
    "metalplategibs": (STEEL, 14, 12, piece(3)),
    "metalplategibs_green": (GREEN, 14, 12, piece(3)),
    "mil_crategibs": (GREEN, 18, 8, piece(4, 1, 0.8)),
    "woodgibs": (WOOD, 20, 6, piece(5, 1, 0.8)),
    "ceilinggibs": (CREAM, 12, 10, piece(6)),
    "cindergibs": (GRAY, 14, 12, piece(7)),
    "rockgibs": ((142, 124, 100), 14, 12, piece(8)),
    "computergibs": (DARK, 12, 10, piece(9)),
    "glassgibs": ((160, 190, 200), 8, 10, piece(10)),
    "fleshgibs": (RED, 10, 8, piece(11)),
    "hgibs": (RED, 10, 10, piece(12)),
    "gib_b_gib": (RED, 10, 8, piece(13)),
    "gib_lung": (RED, 10, 12, piece(14)),
    "gib_b_bone": (CREAM, 12, 5, piece(15)),
    "gib_legbone": (CREAM, 20, 5, piece(16)),
    "gib_skull": (CREAM, 10, 10, piece(17)),
    "uplant1": (GRASS, 40, 56, lambda x, y: 0.6 + cloud(x, y) * 0.3 if abs(x) < 0.7 + 0.6 * y and cloud(x, y) > -0.1 else 1),
    "gman": (GRAY, 8, 8, lambda x, y: 1),
}


def write_tga(path, w, h, pixel):
    """32 bits: pixel(x, y) -> r, g, b, a"""
    out = bytearray(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28))
    for y in range(h):
        for x in range(w):
            r, g, b, a = pixel(x, y)
            out += bytes((b, g, r, a))
    with open(path, "wb") as f:
        f.write(out)


def box(edge, inside, tick):
    def pixel(x, y):
        if x in (0, 15) or y in (0, 15):
            return edge + (255,)
        if tick and (abs((x - 3) - (y - 7)) <= 1 and 3 <= x <= 6 or abs((x - 6) + (y - 10)) <= 1 and 6 <= x <= 12):
            return (255, 190, 60, 255)
        return inside + (255,)

    return pixel


def button(shape):
    """A framed 16 x 16 button; shape(x, y) -> drawn, from its middle"""

    def pixel(x, y):
        if x in (0, 15) or y in (0, 15):
            return (110, 110, 110, 255)
        return (255, 190, 60, 255) if shape(x - 7.5, y - 7.5) else (24, 20, 10, 255)

    return pixel


BUTTONS = {
    "uparrowd": lambda x, y: -3 <= y <= 3 and abs(x) <= y + 3,
    "dnarrowd": lambda x, y: -3 <= y <= 3 and abs(x) <= 3 - y,
    "larrowdefault": lambda x, y: -3 <= x <= 3 and abs(y) <= x + 3,
    "rarrowdefault": lambda x, y: -3 <= x <= 3 and abs(y) <= 3 - x,
    "slider": lambda x, y: abs(x) < 2 and abs(y) < 5,
    "thumb": lambda x, y: abs(y) < 5 and int(y + 8) % 3 == 0 and abs(x) < 4,
    **{f"cls_{k}": lambda x, y: abs(abs(x) - abs(y)) < 1 and abs(x) < 4 for k in "ndf"},
    **{f"min_{k}": lambda x, y: 2 < y < 5 and abs(x) < 4 for k in "ndf"},
}


def ring(x, y):
    """The loading picture: ZDOS's disk"""
    total = [0, 0, 0, 0]
    for sy in range(4):
        for sx in range(4):
            dx, dy = x + (sx + 0.5) / 4 - 32, y + (sy + 0.5) / 4 - 32
            d = (dx * dx + dy * dy) ** 0.5
            if 13 <= d <= 30:
                c = (255, 255, 255) if dx > 0 and dy < 0 else (255, 192, 0)
                total = [total[0] + c[0], total[1] + c[1], total[2] + c[2], total[3] + 1]
    n = total[3]
    return (total[0] // n, total[1] // n, total[2] // n, n * 255 // 16) if n else (0, 0, 0, 0)


# Half-Life's name CONCHARS, a font in its gfx.wad
PLEX = "fonts/ibm/IBMPlexSansCondensed-Medium.otf"
FONTS = {"chat": (PLEX, 10), "fontcon": ("fonts/squaregear/whitrabt.ttf", 14), "font16": (PLEX, 16), "font20": (PLEX, 20)}

# Menu texts CS leaves to Half-Life's strings.lst, by its numbers
STRINGS = {
    74: "Select a command, then press a key for it.",
    147: "Change the screen size and brightness.",
    148: "Change the sound and music volume.",
    149: "Change the keyboard and mouse controls.",
    150: "Go back to the main menu.",
    185: "Load a saved game.",
    186: "Save the current game.",
    187: "Go back to the previous menu.",
    188: "Go back to the game.",
    195: "Order the game.",
    197: "Join a game at once.",
    222: "Change the brightness and glare.",
    223: "Choose a screen size.",
    224: "Go back to the previous menu.",
    235: "Leave the current game and quit?",
    236: "Quit the game?",
    286: "Find a game on the Internet.",
    288: "Talk to other players.",
    290: "Join or start a game on the local network.",
    292: "Change your name, logo, and player model.",
    312: "Go back to the game.",
    313: "Leave the current game.",
    425: "Go back to the main menu.",
}


def main():
    folder, out = sys.argv[1:]
    textures = missing(folder)
    os.makedirs(out + "/gfx/shell", exist_ok=True)
    write_wad(out + "/halflife.wad", textures)
    os.makedirs(out + "/sprites", exist_ok=True)
    os.makedirs(out + "/models", exist_ok=True)
    for name, (kind, palette, frames) in SPRITES.items():
        write_sprite(f"{out}/sprites/{name}.spr", kind, palette, frames)
    for name, (color, w, h, level) in MODELS.items():
        write_sprite(f"{out}/models/{name}.mdl", HOLES, dark_light(color), [(w, h, level)])
    for name, edge, inside, tick in (
        ("cb_empty", (110, 110, 110), (0, 0, 0), False),
        ("cb_checked", (110, 110, 110), (0, 0, 0), True),
        ("cb_over", (255, 190, 60), (30, 24, 8), False),
        ("cb_down", (255, 190, 60), (80, 60, 20), False),
        ("cb_disabled", (60, 60, 60), (20, 20, 20), False),
    ):
        write_tga(f"{out}/gfx/shell/{name}.tga", 16, 16, box(edge, inside, tick))
    for name, shape in BUTTONS.items():
        write_tga(f"{out}/gfx/shell/{name}.tga", 16, 16, button(shape))
    write_tga(out + "/gfx/lambda64.tga", 64, 64, ring)
    # over the valve folder's package:
    os.makedirs(folder + "/fonts", exist_ok=True)
    for name, (path, size) in FONTS.items():
        with open(f"{folder}/fonts/{name}.font", "w") as f:
            f.write(f"path {path}\nsize {size}\n")
    with open(f"{folder}/gfx/shell/strings.lst", "r+", encoding="latin1", newline="") as f:
        own = {line.split()[0] for line in f if line.strip()}
        f.seek(0, 2)
        f.writelines(f'\r\n{n}\t"{text}"' for n, text in STRINGS.items() if str(n) not in own)
    copies = sum(1 for t in textures.values() if t[2])
    print(f"{copies} textures copied from other maps' WADs")
    print(f"{len(textures) - copies} textures drawn in place of Half-Life's")


main()
