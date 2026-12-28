# Exelvision EXL 100 for TRX64U MultiCore

The French home computer Exelvision EXL 100 (1984), and the Exeltel, for TRX64U MultiCore on the C64 Ultimate and the Ultimate 64 Elite II (XC7A50T or XC7A100T).
The machine is the work of Carlos Palmero (shaeon), https://github.com/shaeon/exl100, GPL-3.0-or-later; `PROVENANCE.md` names every file and every change.

**Experimental.** 0.1.2 changes the delete key and the sound (Changelog below); neither is tried on a board yet.

## What you need

- MultiCore host 0.3.8 or later; `Restart Core` needs host 0.4.0.
- Your own ROM files in `cores/exelvision/roms/` on the card or stick, none is in this repository: `exl100in.bin` (2,048 bytes) and `exl100_7041.bin` (4,096 bytes). For the Exeltel also
  `exeltel_7040.bin`, `exeltel14.bin` or `amper.bin`, and `cm62312.bin` (speech). Optional: `exelmemoire.rom`, `exeldisk.rom`. The menu names a file that is missing or wrong.
- Exelbasic is a cartridge: without one the machine has no BASIC.

Problems and wishes: https://github.com/Jondalar/TRX64U-MultiCore/issues

## What is checked

| What | Where | Run |
|---|---|---|
| The machine of shaeon/exl100 (GPL-3.0-or-later), with two changes (`PROVENANCE.md` C1, C2) | `cores/exelvision/rtl/exl100/` | |
| TMS7000 against the Python reference, 40 random programs (70x0 and 70x2) | `sim/cpu/` | `bash cores/exelvision/sim/cpu/run.sh` |
| Both CPUs, mailbox, TAL004 decode, SRAM, TMS3556 picture against a reference from the VRAM; cartridge in block RAM, in a DDR2 model, and the core's hybrid | `sim/machine/` | `bash cores/exelvision/sim/machine/run.sh` |
| The virtual MC14497: all 62 channels as datasheet frames | `sim/ir/` | `bash cores/exelvision/sim/ir/run.sh` |
| The input path: C64 matrix and USB tables against the generator's lists, the key sequencer, delete and Backspace, the app's key events, both joysticks and the port choice | `sim/keys/` | `bash cores/exelvision/sim/keys/run.sh` |
| Typing with the real firmware: both keyboards, SHIFT, short and overlapping presses, delete; checked is what the 7041 hands to the 7020 | `sim/type/` | `EXL_ROMS=<folder> bash cores/exelvision/sim/type/run.sh`, by hand (the ROMs are your own) |
| Sound (`exelvision_audio.v`): the level, the limit, a tone of 1 kHz passes, one of 44 kHz does not fold back into the audible band | `sim/audio/` | `bash cores/exelvision/sim/audio/run.sh` |
| The TMS5220 (VHDL-2008): GHDL analyses it, turns it into Verilog (`--synth`), a stream of our own makes it talk | `sim/speech/` | `bash cores/exelvision/sim/speech/run.sh` (the image `a8-ghdl`, or `ghdl` on the PATH) |
| S9 tape save: the player of the machine (`exl_k7.v`) plays a .k7 of two blocks, the recorder (`exelvision_rec.v`) records the cassette line into a model of the DDR2 port, `app/lib/k7dec.h` decodes it: the bytes are the played ones | `sim/rec/` | `bash cores/exelvision/sim/rec/run.sh` |
| S10 EXL135 disk: the machine's WD1770 against the block provider (`exelvision_disk.v`), the DDR2 hub and a model of the port: a sector read, a sector written in place, read back after a reset, a write protected image unchanged | `sim/disk/` | `bash cores/exelvision/sim/disk/run.sh` |
| The whole `layer2_exelvision.v` against the host's side: PLL, register window, ROMs and the cartridge loaded through it, picture row by row in the DDR2, 384 x 288, 50 Hz raster, the tape through `keys.k7ctl` and `cfg.tape_len` (the player reads the window's first line), JTAG, Freeze, and five controls that must fail | `sim/l2/` | `bash cores/exelvision/sim/l2/l2.sh` (about 25 minutes) |
| The app: ROM checks, the 7042 made of the 7041 (byte for byte the author's script), the loader, the cartridge, the tape load and save, the EXL135 image with its write-back (negative control), the Exelmemoire (negative control) | `app/tests/` | `bash ci/lint.sh core:exelvision` |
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

Delete: the EXL's own delete key takes the character under the cursor, so at the end of a line it does nothing. The C64's `INST/DEL` and a USB keyboard's Backspace therefore
send cursor left and then delete, and delete to the left as their labels say (held: again and again). The EXL's own delete is `SHIFT` + `INST/DEL` or USB Delete. In the first
column of a line the cursor cannot go further left, so Backspace there takes the first character. A program that reads keys gets two keys for one Backspace.

Sound: the speech chip (the start-up tune is its voice) is limited to the real chip's output range and five times as loud as in 0.1.1, the cassette line 1.7 times, the tape
1.3 times; all of it together cannot wrap around. It is filtered before it is reduced to 48 kHz.


## Changelog

- **0.1.2** (#376): the C64's `INST/DEL` and USB Backspace delete to the left; the sound is louder (speech 5 times, cassette line 1.7 times), cannot wrap around and is filtered before the reduction to 48 kHz.
- **0.1.1**: the keyboard sends every press whole (SHIFT and its release, then the key).
- **0.1.0**: first test version.

## Build

`bash tools/build_local.sh exelvision` builds the bitstream in your own Vivado image, `bash tools/pack_core.sh exelvision` the `.cor`; `docs/upstream/` describes both, the pipeline and the
two FPGA parts. `bash ci/lint.sh core:exelvision` runs the checks. The scripts come from `trx64mc-cli` (`trx64.sources.toml`), `trx64mc-cli update` renews them.
