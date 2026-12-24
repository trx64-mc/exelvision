// SPDX-License-Identifier: GPL-3.0-or-later
// The machine's two clock enables from one clock (T353 D3). Own file of this core; the phase accumulator and the divider are those of
// shaeon/exl100's exl100_top.sv (lines 202-211, GPL-3.0-or-later), with CLK_HZ a parameter.
//   cen_pix   dot clock 7.25 MHz   = clk / 4 at CLK_HZ 29.0 MHz (one pulse in four)
//   cen_cpu   state clock 2.4576 MHz (crystal 4.9152 MHz / 2), a 20-bit phase accumulator
// With `hold` high both stay low and the phases stand (Freeze). Neither is ever high in two consecutive clk (the machine relies on it: exl100.v header). The step is rounded to the nearest integer, so the
// state clock is within one part in 10^5 of 2.4576 MHz at 29.0 MHz.
`timescale 1ns / 1ps
module exelvision_clken #(
    parameter integer CLK_HZ = 29000000
) (
    input  wire clk,
    input  wire rst,
    input  wire hold,                 // Freeze (the app's stop, the menu is open): no enable, the phases stand
    output reg  cen_pix = 1'b0,
    output reg  cen_cpu = 1'b0
);
    // (2457600 / CLK_HZ) * 2^20, rounded
    localparam [20:0] STEP = (64'd2457600 * 64'd1048576 + CLK_HZ / 2) / CLK_HZ;
    reg [1:0]  div4 = 2'd0;
    reg [19:0] acc = 20'd0;
    always @(posedge clk) begin
        if (rst) begin
            div4 <= 2'd0; acc <= 20'd0; cen_pix <= 1'b0; cen_cpu <= 1'b0;
        end else if (hold) begin
            cen_pix <= 1'b0; cen_cpu <= 1'b0;
        end else begin
            div4 <= div4 + 2'd1;
            cen_pix <= (div4 == 2'd3);
            {cen_cpu, acc} <= {1'b0, acc} + STEP;
        end
    end
endmodule
