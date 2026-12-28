#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bench of the sound (tb_audio.sv): the mix's level and limit, the filter to the sample rate. Needs verilator 5. Usage: run.sh   (builds in $BUILD, default a temp folder)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
b=${BUILD:-$(mktemp -d)}; mkdir -p "$b"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD --Mdir "$b/obj" --top-module tb_audio "$here/tb_audio.sv" "$here/../../rtl/exelvision_audio.v" >"$b/build.log" 2>&1 || { tail -30 "$b/build.log"; exit 1; }
"$b/obj/Vtb_audio" | tee "$b/run.log"
grep -q '^ALL PASS' "$b/run.log"
