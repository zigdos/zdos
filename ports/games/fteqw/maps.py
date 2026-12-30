#!/usr/bin/env python3
# maps.py MAPS CSTRIKE: more maps, from the ZIP files and .bsp in the
# folder MAPS, with what belongs to them; files that are there stay
import glob
import os
import sys
import zipfile

FOLDERS = ("maps", "models", "sound", "sprites", "gfx", "overviews")
KINDS = (".bsp", ".nav", ".txt", ".res", ".wad", ".mdl", ".wav", ".spr", ".tga", ".bmp")


def place(path, maps):
    """Where a file of a ZIP goes in CSTRIKE; None: nowhere"""
    parts = path.replace("\\", "/").split("/")
    name = parts[-1]
    stem, kind = os.path.splitext(name.lower())
    if kind not in KINDS or ".." in parts:
        return None
    if kind == ".wad":
        return name
    for i, part in enumerate(parts[:-1]):
        if part.lower() in FOLDERS:
            return "/".join([part.lower(), *parts[i + 1 :]])
    return "maps/" + name if stem in maps else None


def install(files, read, out):
    names = [f.replace("\\", "/").split("/")[-1].lower() for f in files]
    maps = {n[:-4] for n in names if n.endswith(".bsp")}
    for f in files:
        to = place(f, maps)
        if to is None or os.path.exists(os.path.join(out, to)):
            continue
        os.makedirs(os.path.dirname(os.path.join(out, to)), exist_ok=True)
        with open(os.path.join(out, to), "wb") as o:
            o.write(read(f))
    return sorted(maps)


def main():
    folder, out = sys.argv[1:]
    added = []
    for path in sorted(glob.glob(glob.escape(folder) + "/*")):
        if path.lower().endswith(".zip"):
            with zipfile.ZipFile(path) as z:
                added += install([n for n in z.namelist() if not n.endswith("/")], z.read, out)
        elif path.lower().endswith(".bsp"):
            with open(path, "rb") as f:
                added += install([os.path.basename(path)], lambda _: f.read(), out)
    print("Maps added:", " ".join(added) or "none")


main()
