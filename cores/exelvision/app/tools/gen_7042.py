#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Makes the two include files of the 7042 builder (T353 D13): lib/rom7042.inc (the code and table the author's tools/hacer_7042.py puts into the free space of the 7041's
logo, at FC18-FFED) and tests/golden7042.inc (a synthetic 7041 that satisfies the script's asserts, and what the script makes of it). The synthetic ROM is no dump of anything:
a fixed pseudo random fill with the handful of bytes the script checks. The C++ builder in lib/exelvision.cc must give the golden bytes from the golden input.
usage: gen_7042.py <lib/rom7042.inc> <tests/golden7042.inc>"""
import importlib.util, os, sys

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("hacer_7042", os.path.join(here, "hacer_7042.py"))
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)

def synthetic():
    x = 0x1234567
    r = bytearray(4096)
    for i in range(4096):
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        r[i] = (x >> 16) & 255
    r[0x361:0x368] = bytes([0xA7, 0x04, 0x04, 0xFC, 0x8E, 0xF1, 0x77])
    r[0x2EB:0x2EF] = bytes([0x88, 0xF7, 0x22, 0x11])
    r[0x1D0:0x1D2] = bytes([0x5D, 0x0E])
    r[0x1D8:0x1DB] = bytes([0xAA, 0xF1, 0xE5])
    for canal in (7, 11, 19, 14, 27, 31, 45, 6, 25):
        r[0x662 + canal] = 0x5A
    r[0xC18:0xFEE] = bytes(0xFEE - 0xC18)           # the logo's space is free in the original: the script writes there
    return bytes(r)

def arr(name, b, per=16):
    s = "static const uint8_t %s[%d] = {\n" % (name, len(b))
    for i in range(0, len(b), per):
        s += "    " + ", ".join("0x%02X" % v for v in b[i:i + per]) + ",\n"
    return s + "};\n"

def main():
    src = synthetic()
    out = h.parchea(src)
    code_end = max(i for i in range(0xC48, 0xFEE) if out[i]) + 1
    tab = out[0xC18:0xC48]
    entry = [tab[2 * i] << 8 | tab[2 * i + 1] for i in range(24)]
    with open(sys.argv[1], "w") as f:
        f.write("// Made by tools/gen_7042.py from tools/hacer_7042.py (the author's, GPL-3.0-or-later): the handlers of the 7042's own commands, at FC48 in the 7042's ROM.\n")
        f.write("// Their addresses are the entries 7, 0C, 0D, 13, 15 and 17 of the command table (the other entries of it come from the person's 7041).\n")
        f.write(arr("k7042_code", out[0xC48:code_end]))
        f.write("static const uint16_t k7042_entry[6] = { 0x%04X, 0x%04X, 0x%04X, 0x%04X, 0x%04X, 0x%04X };   // commands 07, 0C, 0D, 13, 15, 17\n" % tuple(entry[i] for i in (7, 0xC, 0xD, 0x13, 0x15, 0x17)))
    with open(sys.argv[2], "w") as f:
        f.write("// Made by tools/gen_7042.py: a synthetic 7041 and the 7042 the author's script makes of it.\n")
        f.write(arr("golden_7041", src))
        f.write(arr("golden_7042", out))

main()
