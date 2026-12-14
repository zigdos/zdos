#!/usr/bin/env python3
# The color glyphs COLOR=... of compare.sh dumps
# (build/freetype-tests/build/color-*.bgra) as PNG files, over white:
#   topng.py [PATTERN]
import glob, struct, sys
from PIL import Image
for p in glob.glob(sys.argv[1] if len(sys.argv) > 1 else 'build/freetype-tests/build/color-*.bgra'):
    d = open(p, 'rb').read()
    w, h = struct.unpack('<II', d[:8])
    if w == 0 or h == 0: continue
    px = d[8:]
    if len(px) == 4 * w * h:
        img = Image.frombytes('RGBA', (w, h), px, 'raw', 'BGRa')
    else:
        img = Image.frombytes('L', (w, h), px)
    bg = Image.new('RGBA', (w, h), 'white')
    bg.alpha_composite(img.convert('RGBA'))
    bg.convert('RGB').save(p[:-5] + '.png')
    print(p[:-5] + '.png', w, h)
