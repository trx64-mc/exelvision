#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes lpc.hex (one byte a line): a stream of TMS5220 frames of our own for tb_vsp.sv, no speech of a third party.
Format (the chip's, as MAME's tms5220.cpp parses it): the bits of the stream go into the bytes from the lowest bit up; each field is sent from its highest bit.
A voiced frame: energy 4 bits, repeat 1, pitch 6, K1..K10 of 5 5 4 4 4 4 4 3 3 3 bits; the stop frame is energy 15. 12 voiced frames of rising energy, one repeat
frame, a silent frame, the stop frame (about 0.4 s of sound at 8 kHz)."""
import sys
bits = []
def field(v, n):
    for i in range(n - 1, -1, -1):
        bits.append((v >> i) & 1)
K = (5, 5, 4, 4, 4, 4, 4, 3, 3, 3)
def voiced(e, p, ks):
    field(e, 4); field(0, 1); field(p, 6)
    for n, k in zip(K, ks):
        field(k, n)
for f in range(12):
    voiced(3 + f // 2, 18 + (f % 3), [12, 20, 8, 6, 7, 8, 7, 4, 4, 3])
field(7, 4); field(1, 1)                  # a repeat frame: energy 7, the rest of the previous frame
field(0, 4)                               # a silent frame
field(15, 4)                              # stop
while len(bits) % 8:
    bits.append(0)
out = []
for i in range(0, len(bits), 8):
    out.append(sum(b << j for j, b in enumerate(bits[i:i + 8])))
out += [0] * 16                           # the chip may read a little beyond the stop frame
open(sys.argv[1] if len(sys.argv) > 1 else "lpc.hex", "w").write("".join("%02x\n" % b for b in out))
print("%d bytes" % len(out))
