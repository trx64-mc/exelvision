#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# exl_ir_tx alone: every channel as the datasheet frame. Needs verilator 5.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
b=${BUILD:-$(mktemp -d)}
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --Mdir "$b/obj_ir" --top-module tb_ir \
    "$here/tb_ir.sv" "$here/../../rtl/exl100/exl_ir_tx.v" >"$b/build_ir.log" 2>&1 || { tail -30 "$b/build_ir.log"; exit 1; }
( cd "$b" && ./obj_ir/Vtb_ir ) | tee "$b/run_ir.log"
grep -q '^ALL PASS' "$b/run_ir.log"
