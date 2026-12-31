# Provenance

Every third-party file of this repository, where it came from, and what was changed. A file listed as "unchanged" is a byte-exact copy
(sha256 in the table). Each change to a copied file is its own commit and is listed under "Changes".

## shaeon/exl100 (Exelvision EXL 100 / Exeltel)

- Source: https://github.com/shaeon/exl100, commit `986a54055ef591eda746b5e8c9a4760203c6b6e9` (2026-11-18, "RAMs de la Exelmemoire con
  no_rw_check"), read 2026-12-24 (T353 D1).
- Author: Carlos Palmero (Shaeon), Copyright (C) 2026. Licence: GNU General Public License version 3 or (at your option) any later version
  (README "License"; `LICENSE` of this repository is that repository's copy). The repository's own files have no per-file header; they rest on that
  licence. `fdc1772.v`, `floppy.v` (Till Harbaum, gyurco, https://github.com/mist-devel/fdc1772-verilator, GPL v3) and `TMS5220.vhd`
  (d18c7db, https://github.com/d18c7db/TMS5220_FPGA, GPL v3) carry their own notices in their headers; those stay.
- Not taken: `exl100_top.sv`, `exl_mem.v`, `exl_sdram.v`, `exl_ps2.v`, `exl_memoire_sd.v`, `common/` (MiST modules, board frame), the MiST/MiSTer
  wrappers, and every ROM, `.hex` and disk image under `sd/`, `roms/`, `discos/` (third-party ROMs; none of them is in this repository).

| File here (`cores/exelvision/rtl/exl100/`) | Source file (`rtl/`) | sha256 of the copy as taken | State |
|---|---|---|---|
| `TMS5220.vhd` | `TMS5220.vhd` | `b4fa361f487f9e3a0b2a895775d4c48fcda82b02d060b150ef7f58cecbf764a3` | unchanged |
| `exl100.v` | `exl100.v` | `e9c61d069722884fbf57896d56101adb6af35c1f18689cb51dc987e6da884310` | changed (C1) |
| `exl135.v` | `exl135.v` | `6b82201dd933dcd2532f2b9462542305abddc3a390963cda567c9c701496c798` | unchanged |
| `exl_ir_tx.v` | `exl_ir_tx.v` | `bd814f1f4f616d3e997076af31ac53fa9d26313a01e46c9f8716d400e9b5bfb0` | unchanged |
| `exl_k7.v` | `exl_k7.v` | `bfd196f925315204a3b416eac4d4b3f051a7e61302be4997bb98f44c71fc9a20` | unchanged |
| `exl_modem.v` | `exl_modem.v` | `0f6b516c828eb117eb3ee31e2ee2a9c439ca7153f681a5b439ada56c379bb23a` | unchanged |
| `exl_raton.v` | `exl_raton.v` | `ac5aa0a6d166f55558c1ea74a088c65329521c1ba4c603e0eafb48f465516ab6` | unchanged |
| `exl_uart_tx.v` | `exl_uart_tx.v` | `5169a2524ba34f970c6518bb9320b733ca422ab0dcc420bd9da7b5f0c1d3366d` | unchanged |
| `exl_vsm.v` | `exl_vsm.v` | `d7e483f9c3d6d2a94a0191a2a4d665f21832d061e92f958925d365b11c9ac70d` | unchanged |
| `fdc1772.v` | `fdc1772.v` | `90f8c7c575ffcba551cc5f833d8efdb18d0e1be12a24df29f071dcb2107250da` | changed (C2) |
| `floppy.v` | `floppy.v` | `758ea129ed7fdf91b50c2ecd38df872a260f2d0af4b9b0c0287debc9b4cd61e3` | unchanged |
| `tms3556.v` | `tms3556.v` | `ae772f844ca9d50625e2eb0f5bd71f81689592334c85e6aa3daa164e604a43b4` | unchanged |
| `tms7000.v` | `tms7000.v` | `eba1e6ec2ed1657478381f2ebcec25e5fda4fcdd107094497b2eb5dd6c642854` | unchanged |

Test files of the same commit (`test/` there, GPL as above), used by `cores/exelvision/sim/cpu/run.sh` (our script, replaces that Makefile's `cpu` rule):

| File here | Source file | sha256 | State |
|---|---|---|---|
| `cores/exelvision/sim/cpu/tb_tms7000.v` | `test/tb_tms7000.v` | `216f34361b57941eb92372db93e1d1db21352cce2ffb52d3e085f2ca6679e9d3` | unchanged |
| `cores/exelvision/sim/cpu/tb_perif.v` | `test/tb_perif.v` | `9425c743f9e10a55e426b46451505c8720864f13ebeb602cea6be926b7416e0a` | unchanged |
| `cores/exelvision/sim/cpu/gen_prog.py` | `test/gen_prog.py` | `f55e77376e86c520e44dbe3bf48579f3b9fe3d6d49cdd3e2a3b623bad5a72c72` | unchanged |
| `cores/exelvision/sim/cpu/gen_perif.py` | `test/gen_perif.py` | `fe21b83d0c33a62a2a5c3daff4c53afb6a0ba12cc0facadcd5d9587a50c5144b` | unchanged |
| `cores/exelvision/sim/cpu/tms7000_ref.py` | `test/tms7000_ref.py` | `1aa21a61de17c27e2068fbb07b711ab75296a3b2047528818be9c1aa8e3298e3` | unchanged |
| `cores/exelvision/sim/cpu/compara.py` | `test/compara.py` | `84c14276c041fa982f087b030e0ff96be08387e0d85a962d17812edb64cf03a5` | unchanged |
| `cores/exelvision/app/tools/hacer_7042.py` | `tools/hacer_7042.py` | `410a77d09939f19eb1dca7620f8845ba3119e09133eb1af13544ce50dd6919e1` | unchanged |

## Blocks of the foundation

The copies of blocks of [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation) under `blocks/` are listed in `trx64.sources.toml` with block, original path, SHA-256 and kit release.
The large-core host files and the SD card block `sd-slow` are of kit-0.3.0.

## Changes

- **C1 `exl100.v` (T353 D4).** Two parameters `CART_EXT` and `MEMO_EXT`, default `MEM_EXT`: with `MEM_EXT = 1` the cartridge, and the Exelmemoire RAM and its CROS, can stay in
  block RAM while the rest of the external memory (EXL135, Exeltel system ROM, speech ROM, tape) goes to the DDR2. The external-access terms (`ext_cart`, `ext_memo`, new
  `ext_sis`, `ext_hit`, `mem_addr`, `di20`) follow the three parameters; the cartridge's ROM is not written by the CPU in either memory (the source did so only for the Exeltel's
  pages); the cartridge's block RAM starts as FF (an empty slot reads FF, as the bus without a device does); the RAM of the Exelmemoire has Xilinx's `ram_style = "block"` in place of the Quartus attribute `ramstyle = "no_rw_check"`. With `MEM_EXT = 0` or `1` and the two new
  parameters left at their default the machine is the source's (the bench `sim/machine/run.sh` runs the two source variants and the hybrid).
- **C2 `fdc1772.v` (T353).** The parameters moved into the module header (`#(...)`) and the ports' ranges `[W:0]` written `[FD_NUM-1:0]`: the source declares `localparam W` in
  the body after the ports that use it, which Verilator accepts and Yosys (and the Verilog rules) do not; no behaviour changes.
