// SPDX-License-Identifier: GPL-3.0-or-later
// A stand-in for rtl/exl100/TMS5220.vhd in benches that Verilator builds (it does not read VHDL): the same ports, no sound, /INT and /READY never raised.
`timescale 1ns / 1ps
module TMS5220 (
    input  wire I_OSC, input wire I_ENA, input wire I_WSn, input wire I_RSn, input wire I_DATA, input wire I_TEST, input wire [7:0] I_DBUS,
    output wire [7:0] O_DBUS, output wire O_RDYn, output wire O_INTn,
    output wire O_M0, output wire O_M1, output wire O_ADD8, output wire O_ADD4, output wire O_ADD2, output wire O_ADD1, output wire O_ROMCLK,
    output wire O_T11, output wire O_IO, output wire O_PRMOUT, output wire signed [13:0] O_SPKR
);
    assign O_DBUS = 8'h00; assign O_RDYn = 1'b0; assign O_INTn = 1'b1;
    assign O_M0 = 1'b0; assign O_M1 = 1'b0; assign O_ADD8 = 1'b0; assign O_ADD4 = 1'b0; assign O_ADD2 = 1'b0; assign O_ADD1 = 1'b0; assign O_ROMCLK = 1'b0;
    assign O_T11 = 1'b0; assign O_IO = 1'b0; assign O_PRMOUT = 1'b0; assign O_SPKR = 14'sd0;
endmodule
