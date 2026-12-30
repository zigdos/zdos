#!/usr/bin/env python3
# bots.py PACKAGE: fewer words from the bots of package_cstrike.pk3.
# Where they run to is no longer said; the rest (the bomb, "Stop
# shooting me!") at most once in PAUSE seconds. Changes progs.dat.
import os
import struct
import sys
import zipfile

PAUSE = 15.0
ADD, LT, LOAD_FUNCTION, STORE_ENTITY, IF, CALL1, CALL2, CALL3, GOTO, DONE = 6, 22, 29, 34, 49, 105, 106, 107, 61, 0


class Progs:
    def __init__(self, data):
        self.data = bytearray(data)
        h = struct.unpack_from("<14i", data)
        if h[0] != 7 or (h[8] - h[2]) // h[3] < 8:
            raise ValueError("not the expected kind of progs.dat")
        self.code, self.functions, self.strings, self.globals = h[2], h[8], h[10], h[12]
        self.count, self.function_count = h[3], h[9]
        self.names = {}
        self.defs = []
        for i in range(h[5]):
            kind, at, name = struct.unpack_from("<HHi", data, h[4] + i * 8)
            self.defs.append((kind & 0x7FFF, at, self.text(name)))
        self.def_table = h[4]

    def text(self, at):
        at += self.strings
        return self.data[at : self.data.index(0, at)].decode("latin1")

    def value(self, at):
        return struct.unpack_from("<i", self.data, self.globals + at * 4)[0]

    def put_number(self, at, value):
        struct.pack_into("<f", self.data, self.globals + at * 4, value)
        for i, (_, a, _) in enumerate(self.defs):
            if a == at:
                struct.pack_into("<H", self.data, self.def_table + i * 8, 2)

    def get(self, i):
        return struct.unpack_from("<4H", self.data, self.code + i * 8)

    def put(self, i, op, a=0, b=0, c=0):
        struct.pack_into("<4H", self.data, self.code + i * 8, op, a & 0xFFFF, b & 0xFFFF, c)

    def function(self, name):
        for i in range(self.function_count):
            first, _, _, _, at = struct.unpack_from("<5i", self.data, self.functions + i * 36)
            if first > 0 and self.text(at) == name:
                return first
        raise ValueError(f"no {name}")

    def string(self, start):
        return [at for kind, at, _ in self.defs if kind == 1 and self.text(self.value(at)).startswith(start)]

    def named(self, name):
        return next(at for _, at, n in self.defs if n == name)


def expect(p, first, ops):
    if [p.get(first + i)[0] for i in range(len(ops))] != ops:
        raise ValueError("other code than expected")


def quiet(data):
    p = Progs(data)
    say = p.function("NSBot::ChatSayTeam")
    end = p.function("csbot::RunToHostages")
    while p.get(end)[0] != DONE:
        end += 1
    call = [LOAD_FUNCTION, STORE_ENTITY, STORE_ENTITY]
    expect(p, say, call + [CALL2, STORE_ENTITY, DONE])
    expect(p, end - 5, call + [CALL1, STORE_ENTITY, DONE])

    # WHERE THEY RUN TO
    words = p.string("Going to run to ")
    count = 0
    for i in range(p.count):
        op, a, b, c = p.get(i)
        if op not in (CALL1, CALL3) or b not in words:
            continue
        # A name put together first is said by the next call:
        while p.get(i)[0] != CALL1:
            i += 1
        p.put(i, GOTO, 1)
        count += 1
    if count != len(words) or count < 2:
        raise ValueError("not all announcements found")

    # A PAUSE BETWEEN THE OTHERS, its code in place of RunToHostages'
    # last words, its two numbers in place of two unused texts
    wait, pause = words[:2]
    p.put_number(wait, 0)
    p.put_number(pause, PAUSE)
    time = p.named("time")
    late = p.get(say)[3]
    free = end - 4
    p.put(end - 5, DONE)
    p.put(free, ADD, time, pause, wait)
    for i in range(3):
        p.put(free + 1 + i, *p.get(say + i))
    p.put(free + 4, GOTO, say + 3 - (free + 4))
    p.put(say, LT, time, wait, late)
    p.put(say + 1, IF, late, 4)
    p.put(say + 2, GOTO, free - (say + 2))
    return bytes(p.data)


def main():
    path = sys.argv[1]
    with zipfile.ZipFile(path) as old, zipfile.ZipFile(path + ".new", "w") as new:
        for item in old.infolist():
            data = old.read(item)
            if item.filename == "progs.dat":
                data = quiet(data)
            new.writestr(item, data)
    os.replace(path + ".new", path)
    print("The bots say less")


try:
    main()
except (ValueError, StopIteration) as e:
    if os.path.exists(sys.argv[1] + ".new"):
        os.remove(sys.argv[1] + ".new")
    print(f"The bots are left as they are: {e}")
