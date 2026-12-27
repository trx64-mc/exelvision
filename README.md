# Exelvision EXL100

A TRX64 MultiCore core for c64u (xc7a50tfgg484-1), made with `trx64mc-cli init` (profile standard). Everything in this repository is
yours: change the HDL, the app, the scripts and the workflow as you need. Nothing here reads core-example or any other checkout.

| Path | What it is |
|---|---|
| `cores/exelvision/` | the core: `core.toml` (build and package settings), `layer2_exelvision.v`, `exelvision.xdc`, `rtl/`, `app/`, `sim/` |
| `cores/exelvision/stage.toml` | where the large-core build stages each input file (`[files]`: stage path = file of this repository) |
| `blocks/<group>/<name>/` | the kit components you imported (kit `kit-0.1.0`), with their notices; only the files `stage.toml` lists are built |
| `tools/` | the build, lint, test and package scripts (`bash tools/<stage>.sh`); CI runs the same scripts |
| `sdk.pin` | the exact App SDK release (`sdk-0.7.5`) |
| `trx64.toml` | repository settings (`[vivado]` host and image, `[registry]`) |
| `trx64.sources.toml` | where imported files came from (pristine sha256); only `trx64mc-cli update` reads it, the build never does |
| `trx64.answers.toml` | the answers this project was made from; `trx64mc-cli init --answers trx64.answers.toml --non-interactive --store STORE DIR` makes it again |
| `tests/` | the project's own checks (`bash tools/test.sh`) |

## State (2026-12-24, T353 in TRX64U-MultiCore)

The gateware is routed (Vivado 2024.1 on the builder, `tools/stage_core.py`, run 6): 23,583 LUT, 54.5 of 75 block RAM tiles, 57 DSP (24 of them in the machine: the speech chip's
lattice filter, the 7020's MPY, the tape-rate multiplier of `exl_uart_tx.v`; the layer2's own 2 are gone), WNS 0.252 ns, WHS 0.052 ns, `check_timing` finds no register without a
clock, and `report_cdc` lists no critical row at the core's logic (`l2/`); the critical rows that remain (`kb/keys_reg`, `ult/spk_gain_reg`, the DDR2 pins, the debug master) are
the host's. Nothing here has run on the board yet; the real ROMs are the person's own and the first run with them is a board step.

| What | Where | Run |
|---|---|---|
| The machine of shaeon/exl100 (GPL-3.0-or-later), with two changes (`PROVENANCE.md` C1, C2) | `cores/exelvision/rtl/exl100/` | |
| TMS7000 against the Python reference, 40 random programs (70x0 and 70x2) | `sim/cpu/` | `bash cores/exelvision/sim/cpu/run.sh` |
| Both CPUs, mailbox, TAL004 decode, SRAM, TMS3556 picture against a reference from the VRAM; cartridge in block RAM, in a DDR2 model, and the core's hybrid | `sim/machine/` | `bash cores/exelvision/sim/machine/run.sh` |
| The virtual MC14497: all 62 channels as datasheet frames | `sim/ir/` | `bash cores/exelvision/sim/ir/run.sh` |
| The input path: C64 matrix and USB tables against the generator's lists, the key sequencer, the app's key events, both joysticks and the port choice | `sim/keys/` | `bash cores/exelvision/sim/keys/run.sh` |
| Typing with the real firmware: both keyboards, SHIFT, short and overlapping presses; checked is what the 7041 hands to the 7020 | `sim/type/` | `EXL_ROMS=<folder> bash cores/exelvision/sim/type/run.sh`, by hand (the ROMs are your own) |
| The TMS5220 (VHDL-2008): GHDL analyses it, turns it into Verilog (`--synth`), a stream of our own makes it talk | `sim/speech/` | `bash cores/exelvision/sim/speech/run.sh` (the image `a8-ghdl`, or `ghdl` on the PATH) |
| S9 tape save: the player of the machine (`exl_k7.v`) plays a .k7 of two blocks, the recorder (`exelvision_rec.v`) records the cassette line into a model of the DDR2 port, `app/lib/k7dec.h` decodes it: the bytes are the played ones | `sim/rec/` | `bash cores/exelvision/sim/rec/run.sh` |
| S10 EXL135 disk: the machine's WD1770 against the block provider (`exelvision_disk.v`), the DDR2 hub and a model of the port: a sector read, a sector written in place, read back after a reset, a write protected image unchanged | `sim/disk/` | `bash cores/exelvision/sim/disk/run.sh` |
| The whole `layer2_exelvision.v` against the host's side: PLL, register window, ROMs and the cartridge loaded through it, picture row by row in the DDR2, 384 x 288, 50 Hz raster, the tape through `keys.k7ctl` and `cfg.tape_len` (the player reads the window's first line), JTAG, Freeze, and five controls that must fail | `sim/l2/` | `bash cores/exelvision/sim/l2/l2.sh` (about 25 minutes) |
| The app: ROM checks, the 7042 made of the 7041 (byte for byte the author's script), the loader, the cartridge, the tape load and save, the EXL135 image with its write-back (negative control), the Exelmemoire (negative control) | `app/tests/` | `bash tools/test.sh` |
| The app linked for RISC-V and run alone in ue2emu: the core is identified and its ROM page names a wrong file with the SHA-1 it expects | `tools/emu_round.sh` | see the header of the script (needs `UE2EMU_BIN`, `UE2EMU_ROMS`) |

The benches need Verilator 5 and Python 3. No ROM, cartridge, disk or tape image of a third party is in this repository.

Memory (T353 D4, hybrid build): block RAM holds the VRAM (32 KB), the CPU ROMs, the SRAM, the cartridge (32 KB), the Exelmemoire RAM (16 KB) and the CROS (8 KB); the DDR2
window at 0x02000000 holds the Exeltel system ROM (0x40000), the tape (0x80000), the speech ROM (0xA0000), the EXL135's RAM and boot ROM (0x08000, boot ROM 0x12000), its
disk image (0xC0000, 655,360 bytes) and the tape recorder's symbols (0x160000, 256 KB).

Tape save (S9): `Tape: record` before `SAVE`, `Tape: stop and save .k7` after it; the file is `save_NNN.k7` in the core's folder and is then the tape in the deck. A recording holds at
most 1,048,576 symbols (about 32 KB of data); the decoder takes the half periods of the ROM's write routine as `exl_k7.v` plays them (about 395 us for a 0, 203 us for a 1, a gap of
3 ms ends a block). The real ROM's write routine has not run against it (no ROM): a board step.

The Exeltel / Amper: the app takes the 7040, the 64 KB system ROM and the speech ROM from the person's files, and builds the 7042 firmware from the 7041 as the source core does.
The modem bridge to the network and the 64 KB Exelmemoire are not built. The Exelmouse: the registers and the base's mouse sink are wired (its sign convention is not proven: board step).

Keyboard: every key press is sent whole, however short: the EXL's SHIFT, CTL or FCT as a key of its own, then the key (`exelvision_kbd.v`, `exelvision_keys.v`). On the C64 keyboard
letters, digits, SHIFT + digit and the punctuation type what the key says; the EXL's accents come its own way: tap SHIFT, then the digit (2 é, 7 è, 9 ç, 0 à). On a USB keyboard:
AZERTY by label, or by position.

## Local commands

```sh
git add -A && git commit -m "Initial project"   # your first commit; managed updates need a clean checkout with it
trx64mc-cli doctor                               # tools, caches, the pinned SDK's requirements, wiring, paths; changes nothing
trx64mc-cli restore                              # the pinned SDK into .sdk/ (once; then offline)
bash tools/lint.sh && bash tools/test.sh         # or: trx64mc-cli lint / trx64mc-cli test
bash tools/build.sh                              # Vivado in your vivado-env image (trx64.toml [vivado] image), then the .cor
bash tools/package.sh build/exelvision/out/exelvision.bit   # the .cor from an existing bitstream
trx64mc-cli outdated                             # newer kit, SDK, the tools version; the pinned SDK's requirements
```

`bash tools/build.sh` stages the project from `cores/exelvision/stage.toml` with `tools/stage_core.py` (or runs your own `tools/build_core.sh`
or `cores/exelvision/build.tcl`). `bash tools/build.sh --stage-only` previews the stage without Vivado. `bash tools/test.sh` runs the C++ app
tests of `cores/exelvision/app/tests` against the SDK restored by `trx64mc-cli restore`; `bash tools/test.sh --require-sdk` fails without it.

Only the files `stage.toml` lists (and the core's own files `core.toml` names) are built. The other files of an imported component, its
variants for example, are there for reference: editing one has no effect until a row of `stage.toml` maps it.

Building works before the first commit. `update` needs a git checkout with a committed HEAD and no uncommitted change.

## Troubleshooting

- `Missing SDK ... Run trx64mc-cli restore`: the SDK of `sdk.pin` is not in `.sdk/` yet. Restore once with the network, or
  `trx64mc-cli restore --archive trx64-sdk-<version>.tar.gz` from a copy.
- `Unable to find image` / `--pull=never`: build your Vivado image first (`trx64mc-cli setup vivado --dry-run` lists the steps).
- `Missing or failing WNS`: timing failed; see `build/exelvision/out/timing.rpt` and `vivado.log`.
- A file `tests/test_project.py` (test_source_history, `bash tools/test.sh`) reports missing from `trx64.sources.toml`: restore it from
  git, or stop tracking it with `trx64mc-cli detach ID`.

## Registry (optional)

Publishing is off (`trx64.toml [registry] publish = false`). To list releases of this core in the TRX64 MultiCore registry, register
as a maintainer with `trx64mc-cli register --dry-run` first, then `trx64mc-cli publish` after a release.

## For coding agents

Work in this repository only. Run `trx64mc-cli doctor --json` first and follow its `next_steps`; a FAILED `build` check means
`bash tools/build.sh` has no flow. Build inputs are `cores/exelvision/core.toml`,
`cores/exelvision/stage.toml` and the files they name. Never edit `trx64.sources.toml` or `sdk.pin` by hand (`trx64mc-cli update` owns
them). Do not commit, push or create remote repositories unless the developer asks. Commands print JSON with `--json`
(`status`, `checks`, `next_steps`; exit 0 ok or notice, 1 failed, 2 invalid input).

## State after the first bitstream (2026-12-24)

Routed in the builder's `vivado-env:2024.1` image: LUT 22,355 of 32,600 (the layer2 part 8,562; the host holds the rest), block RAM 54.5 of 75 tiles, WNS 0.239 ns,
WHS 0.052 ns, no critical warning in the log. Media in the menu: cartridge (.rom, .bin), tape (.k7, load only), Exelmemoire file; the C64 key table is the task
"C64 key table". Not built yet: .k7 save, EXL135 disk, Exeltel (see HANDOVER of the session).
