#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the EXL135 disk path (S10): the WD1770 of the machine against exelvision_disk.v, the DDR2 hub and a model of the host's port. Needs verilator 5.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; core="$(cd "$here/../.." && pwd)"; root="$(cd "$core/../.." && pwd)"
id="$(basename "$core")"; b="$root/build/$id/disk"; mkdir -p "$b"; r="$core/rtl"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --Mdir "$b/obj" --top-module tb_disk "$here/tb_disk.sv" "$r/exelvision_disk.v" "$r/exelvision_ddr.v" \
    "$r/exl100/fdc1772.v" "$r/exl100/floppy.v" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
( cd "$b" && nice -n 15 "$b/obj/Vtb_disk" ) | tee "$b/run.log"
grep -q '^ALL PASS' "$b/run.log"
