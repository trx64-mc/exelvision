#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# TMS7000 against the Python reference (MAME semantics): N instructions of 20 random programs per family (70x0 and 70x2).
# Needs verilator 5 and python3. Usage: run.sh [N]   (default 400). Builds in $BUILD (default: a temp folder).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
rtl="$here/../../rtl/exl100"
n=${1:-400}
b=${BUILD:-$(mktemp -d)}
mkdir -p "$b"
fail=0
for x2 in 0 1; do
    def=(); romb=0xF800; [[ $x2 == 1 ]] && { def=(-DX2); romb=0xF000; }
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-WIDTH -Wno-TIMESCALEMOD ${def[@]+"${def[@]}"} --Mdir "$b/o$x2" --top-module tb_tms7000 \
        "$here/tb_tms7000.v" "$rtl/tms7000.v" >"$b/build$x2.log" 2>&1 || { cat "$b/build$x2.log"; exit 1; }
    for s in $(seq 1 20); do
        ( cd "$b" && python3 "$here/gen_prog.py" prog.bin $s &&
          python3 -c "d=open('prog.bin','rb').read(); open('prog.hex','w').write('\n'.join('%02x'%b for b in d))" &&
          python3 "$here/tms7000_ref.py" prog.bin $romb $n > ref.txt &&
          "./o$x2/Vtb_tms7000" +N=$n | grep -v '^VCD' > dut.txt &&
          python3 "$here/compara.py" ref.txt dut.txt "$x2/$s" ) || fail=1
    done
done
exit $fail
