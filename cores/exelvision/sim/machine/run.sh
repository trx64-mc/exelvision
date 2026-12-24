#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the machine alone with own test programs (no ROM of a third party), twice: cartridge in block RAM, cartridge in a model of the DDR2
# behind rtl/exelvision_ddr.v. Needs verilator 5 and python3.
# Usage: run.sh   (builds in $BUILD, default a temp folder)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core="$here/../.."
b=${BUILD:-$(mktemp -d)}
mkdir -p "$b"
python3 "$here/mkrom.py" "$b"
r="$core/rtl"
files=("$here/tb_machine.sv" "$r/exelvision_clken.v" "$r/exelvision_ddr.v" "$r/exl100/exl100.v" "$r/exl100/tms7000.v" "$r/exl100/tms3556.v" "$r/exl100/exl_ir_tx.v"
    "$r/exl100/exl135.v" "$r/exl100/fdc1772.v" "$r/exl100/floppy.v" "$r/exl100/exl_k7.v" "$r/exl100/exl_modem.v" "$r/exl100/exl_raton.v"
    "$r/exl100/exl_uart_tx.v" "$r/exl100/exl_vsm.v")
for variant in bram ddr hyb; do
    def=(); [[ $variant == ddr ]] && def=(-DEXT); [[ $variant == hyb ]] && def=(-DHYB)
    echo "== cartridge in $variant"
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --public-flat-rw ${def[@]+"${def[@]}"} --Mdir "$b/obj_$variant" --top-module tb_machine \
        "${files[@]}" >"$b/build_$variant.log" 2>&1 || { tail -30 "$b/build_$variant.log"; exit 1; }
    ( cd "$b" && ./obj_$variant/Vtb_machine ) | tee "$b/run_$variant.log"
    grep -q '^ALL PASS' "$b/run_$variant.log"
done
