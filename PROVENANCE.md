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
| `exl100.v` | `exl100.v` | `e9c61d069722884fbf57896d56101adb6af35c1f18689cb51dc987e6da884310` | unchanged |
| `exl135.v` | `exl135.v` | `6b82201dd933dcd2532f2b9462542305abddc3a390963cda567c9c701496c798` | unchanged |
| `exl_ir_tx.v` | `exl_ir_tx.v` | `bd814f1f4f616d3e997076af31ac53fa9d26313a01e46c9f8716d400e9b5bfb0` | unchanged |
| `exl_k7.v` | `exl_k7.v` | `bfd196f925315204a3b416eac4d4b3f051a7e61302be4997bb98f44c71fc9a20` | unchanged |
| `exl_modem.v` | `exl_modem.v` | `0f6b516c828eb117eb3ee31e2ee2a9c439ca7153f681a5b439ada56c379bb23a` | unchanged |
| `exl_raton.v` | `exl_raton.v` | `ac5aa0a6d166f55558c1ea74a088c65329521c1ba4c603e0eafb48f465516ab6` | unchanged |
| `exl_uart_tx.v` | `exl_uart_tx.v` | `5169a2524ba34f970c6518bb9320b733ca422ab0dcc420bd9da7b5f0c1d3366d` | unchanged |
| `exl_vsm.v` | `exl_vsm.v` | `d7e483f9c3d6d2a94a0191a2a4d665f21832d061e92f958925d365b11c9ac70d` | unchanged |
| `fdc1772.v` | `fdc1772.v` | `90f8c7c575ffcba551cc5f833d8efdb18d0e1be12a24df29f071dcb2107250da` | unchanged |
| `floppy.v` | `floppy.v` | `758ea129ed7fdf91b50c2ecd38df872a260f2d0af4b9b0c0287debc9b4cd61e3` | unchanged |
| `tms3556.v` | `tms3556.v` | `ae772f844ca9d50625e2eb0f5bd71f81689592334c85e6aa3daa164e604a43b4` | unchanged |
| `tms7000.v` | `tms7000.v` | `eba1e6ec2ed1657478381f2ebcec25e5fda4fcdd107094497b2eb5dd6c642854` | unchanged |

## Changes
(none yet)
