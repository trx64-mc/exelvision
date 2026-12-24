#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes icon.rgb565 beside this file: the 32 x 32 tile of the host menu (RGB565, little endian, 2048 bytes; record 4 of the .cor).
A stand-in (T353): the letters EXL in a 5 x 7 pixel font, twice the size, over the eight colours of the TMS3556. It is not the logo of the machine or of its
maker; a person who has one to give passes a .png to cor_pack.py --icon."""
import os
import struct

BARS = [(255, 255, 255), (255, 255, 0), (0, 255, 255), (0, 255, 0), (255, 0, 255), (255, 0, 0), (0, 0, 255), (0, 0, 0)]
FONT = {
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
}
img = [[(0, 0, 96)] * 32 for _ in range(32)]
for i, ch in enumerate("EXL"):
    x0 = 1 + i * 10 + (1 if i else 0)
    for gy, row in enumerate(FONT[ch]):
        for gx, bit in enumerate(row):
            if bit == "1":
                for dy in range(2):
                    for dx in range(2):
                        img[4 + gy * 2 + dy][x0 + gx * 2 + dx] = (255, 255, 255)
for y in range(22, 32):
    for x in range(32):
        img[y][x] = BARS[x // 4]
out = bytearray()
for row in img:
    for r, g, b in row:
        out += struct.pack("<H", ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3))
open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon.rgb565"), "wb").write(out)
