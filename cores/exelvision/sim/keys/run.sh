#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the input path (tb_keys.sv): the generated key tables, the key sequencer, the whole path in exelvision_machine.v. Needs verilator 5 and python3.
# Usage: run.sh   (builds in $BUILD, default a temp folder)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core="$here/../.."
b=${BUILD:-$(mktemp -d)}
mkdir -p "$b"
python3 "$core/app/tools/gen_keymaps.py" > "$b/gen.log"
r="$core/rtl"
files=("$here/tb_keys.sv" "$r/exelvision_machine.v" "$r/exelvision_audio.v" "$r/exelvision_clken.v" "$r/exelvision_ddr.v" "$r/exelvision_rec.v" "$r/exelvision_disk.v" "$r/exelvision_keys.v" "$r/exelvision_kbd.v" "$r/exelvision_c64map.v" "$r/exelvision_usbmap.v"
    "$r/exl100/exl100.v" "$r/exl100/tms7000.v" "$r/exl100/tms3556.v" "$r/exl100/exl_ir_tx.v" "$r/exl100/exl135.v" "$r/exl100/fdc1772.v" "$r/exl100/floppy.v"
    "$r/exl100/exl_k7.v" "$r/exl100/exl_modem.v" "$r/exl100/exl_raton.v" "$r/exl100/exl_uart_tx.v" "$r/exl100/exl_vsm.v" "$core/sim/l2/tms5220_stub.v")
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --public-flat-rw --Mdir "$b/obj" --top-module tb_keys "${files[@]}" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
( cd "$here" && "$b/obj/Vtb_keys" ) | tee "$b/run.log"
grep -q '^ALL PASS' "$b/run.log"
