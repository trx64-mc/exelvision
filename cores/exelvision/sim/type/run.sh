#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Typing against the real firmware (tb_type.sv), by hand: EXL_ROMS is a folder with rom20.hex (7020), rom41.hex (7041) and cart.hex (Exelbasic), one byte a line. They are the
# person's own and never go into this repository. Needs verilator 5. Usage: EXL_ROMS=<folder> run.sh   (builds in $BUILD, default a temp folder; a few minutes)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
r="$here/../../rtl"; x="$r/exl100"
b=${BUILD:-$(mktemp -d)}; mkdir -p "$b"
for f in rom20.hex rom41.hex cart.hex; do cp "${EXL_ROMS:?the folder of the ROMs}/$f" "$b/$f"; done
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --public-flat-rw --Mdir "$b/obj" --top-module tb_type "$here/tb_type.sv" \
    "$r/exelvision_kbd.v" "$r/exelvision_keys.v" "$r/exelvision_c64map.v" "$r/exelvision_usbmap.v" "$x/exl100.v" "$x/tms7000.v" "$x/tms3556.v" "$x/exl_ir_tx.v" "$x/exl135.v" \
    "$x/fdc1772.v" "$x/floppy.v" "$x/exl_k7.v" "$x/exl_modem.v" "$x/exl_raton.v" "$x/exl_uart_tx.v" "$x/exl_vsm.v" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
( cd "$b" && ./obj/Vtb_type ) | tee "$b/run.log"
grep -q '^ALL PASS' "$b/run.log"
