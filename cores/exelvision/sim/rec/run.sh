#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the tape recorder (S9): a .k7 of two blocks (255 x 55, 70, header, data) is played by exl_k7.v, recorded by exelvision_rec.v and decoded by app/lib/k7dec.h;
# the decoded bytes must be the played ones. Needs verilator 5, a C++ compiler and python3.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; core="$(cd "$here/../.." && pwd)"; root="$(cd "$core/../.." && pwd)"
id="$(basename "$core")"; b="$root/build/$id/rec"; mkdir -p "$b"
python3 - "$b/rec_in.k7" <<'PY'
import sys, struct
out = bytearray()
for name, typ, start, data in ((b"TEST", 1, 0x2000, bytes(range(1, 21))), (b"DATA", 2, 0x3000, bytes((i * 37 + 5) & 255 for i in range(33)))):
    fin = start + len(data) - 3
    out += bytes([0x55]) * 255 + bytes([0x70]) + name[::-1] + bytes([typ]) + struct.pack("<HH", fin, start) + data
open(sys.argv[1], "wb").write(out)
PY
r="$core/rtl"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --Mdir "$b/obj" --top-module tb_rec "$here/tb_rec.sv" "$r/exelvision_rec.v" "$r/exl100/exl_k7.v" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
( cd "$b" && nice -n 15 "$b/obj/Vtb_rec" ) | tee "$b/run.log"
grep -q FAIL "$b/run.log" && exit 1
"${CXX:-c++}" -std=gnu++11 -Wall -o "$b/test_k7dec" "$here/test_k7dec.cc"
"$b/test_k7dec" "$b/rec_in.k7" "$b/rec_out.bin" "$b/rec_out.cnt"
