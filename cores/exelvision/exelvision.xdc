# SPDX-License-Identifier: GPL-3.0-or-later
# Timing of the Exelvision core's own clock (rtl/exelvision_pll.v; T353 D3). cores/exelvision/build.tcl reads every *.xdc of the core's folder after the host's.
#
# The PLL makes the machine's 29.0 MHz from the host's 100 MHz cpu_clk. Vivado derives it as a related clock (period ratio 100 : 29) and would time every
# path between the domains against the worst edge pair. None of those paths is timed: the domains meet only where a synchronizer or a handshake
# stands, or where the data is quasi-static by construction:
#   - the word of the register block (rtl/exelvision_xfer.v): the data register is written a clock before its toggle moves and does not change until
#     the acknowledge has come back; the toggle and the acknowledge go through two flops of the receiving clock;
#   - the Exelmemoire's write counter, the frame counter, the status byte, the frame buffer's latest and seq: two samples in a row must agree
#     (exelvision_regs.v, layer2_exelvision.v), the audio mix likewise;
#   - the DDR2 hub's request and answer lines (rtl/exelvision_ddr.v): data held until the done toggle has crossed;
#   - the host's keyboard and joystick lines: two flops in exelvision_machine.v; the reset hold, the halt and the held answer: two flops.
# The one group declares the machine's clock asynchronous to every other clock of the design; the host's own groups (host/pins.xdc) do the same for theirs.
set_clock_groups -asynchronous -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_exl_plle2/CLKOUT0}]]
