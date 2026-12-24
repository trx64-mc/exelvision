#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the TMS5220 (rtl/exl100/TMS5220.vhd): GHDL (the image a8-ghdl, run with Apple's `container` or docker) analyses it as VHDL-2008, makes Verilog of it (--synth: the
# proof that the VHDL is synthesizable by a tool), and Verilator runs tb_vsp.sv against that Verilog with a stream of our own (gen_lpc.py). Needs verilator 5, python3 and
# container or docker with the image a8-ghdl. Usage: run.sh   (builds in $BUILD, default a temp folder)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core="$here/../.."
b=${BUILD:-$(mktemp -d)}
mkdir -p "$b"
if command -v ghdl >/dev/null 2>&1; then
    ( cd "$b" && ghdl -a --std=08 -fsynopsys "$core/rtl/exl100/TMS5220.vhd" && ghdl --synth --std=08 -fsynopsys --out=verilog TMS5220 > tms5220_ghdl.v ) > "$b/ghdl.log" 2>&1 || { tail -20 "$b/ghdl.log"; exit 1; }
else
    ct=$(command -v container || command -v docker)
    "$ct" run --rm -v "$core/rtl/exl100:/src:ro" -v "$b:/work" -w /work "${GHDL_IMAGE:-a8-ghdl}" sh -c \
        "ghdl -a --std=08 -fsynopsys /src/TMS5220.vhd && ghdl --synth --std=08 -fsynopsys --out=verilog TMS5220 > /work/tms5220_ghdl.v" > "$b/ghdl.log" 2>&1 || { tail -20 "$b/ghdl.log"; exit 1; }
fi
python3 "$here/gen_lpc.py" "$b/lpc.hex"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --Mdir "$b/obj" --top-module tb_vsp "$here/tb_vsp.sv" "$b/tms5220_ghdl.v" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
( cd "$b" && ./obj/Vtb_vsp ) | tee "$b/run.log"
grep -q '^ALL PASS' "$b/run.log"
