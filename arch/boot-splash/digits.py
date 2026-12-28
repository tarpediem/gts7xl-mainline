#!/usr/bin/env -S uv run --script
# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""digits.py FONT.ttf OUT.bin: the figures of the charging screen (struct digits of gts7xl-bootanim.c)"""
import sys, numpy as np
from PIL import Image, ImageDraw, ImageFont
W, H = 200, 260
font = ImageFont.truetype(sys.argv[1], 210)
adv, out = [], []
for c in "0123456789%":
    im = Image.new("L", (W, H)); x0, y0, x1, y1 = font.getbbox(c)
    s = min(1, (W - 12) / (x1 - x0))
    f = font if s == 1 else ImageFont.truetype(sys.argv[1], int(210 * s))
    b = f.getbbox(c); base = 215
    ImageDraw.Draw(im).text((6 - b[0], base), c, 255, font=f, anchor="ls")
    adv.append(b[2] - b[0] + 12); out.append(np.asarray(im))
open(sys.argv[2], "wb").write(np.array(adv, "<u2").tobytes() + np.stack(out).tobytes())
Image.fromarray(np.hstack(out)).save(sys.argv[2] + ".png")
