// SPDX-License-Identifier: GPL-3.0-or-later
// The core's sound (T353 D10, #376): the machine's mix at its own clock, and its way down to the host's sample rate.
//   exelvision_mix   (clk)  the speech chip (the start-up tune is its voice), the cassette line (a 1-bit line the machine toggles) and, lower, the tape. The chip's
//                           output is -2048 .. 2047 (MAME tms5220 clip_analog: beyond that the real chip's output stops); here limited so and ten times. The line is
//                           +-10240 and the tape +-2048: all three at their highest are -32768 .. 32758, nothing can wrap around.
//   exelvision_decim (mclk) one sample every 256 mclk (the host's sample_en): a second-order CIC filter over the mix (every mclk), so that what the 48 kHz rate
//                           cannot carry is taken out before the rate is reduced, not folded back into the audible band.
`timescale 1ns / 1ps
module exelvision_mix (
    input  wire               clk,
    input  wire signed [13:0] voz,
    input  wire               cas,
    input  wire               tape_on,          // the tape runs and "Tape sound" is on
    input  wire               tape,
    output reg  signed [15:0] mix = 16'sd0
);
    wire signed [11:0] sp = voz > 14'sd2047 ? 12'sd2047 : voz < -14'sd2048 ? -12'sd2048 : voz[11:0];
    wire signed [15:0] sp2 = $signed({{3{sp[11]}}, sp, 1'b0}), sp8 = $signed({sp[11], sp, 3'b000});
    wire signed [15:0] line = cas ? 16'sd10240 : -16'sd10240;
    wire signed [15:0] tp = tape_on ? (tape ? 16'sd2048 : -16'sd2048) : 16'sd0;
    always @(posedge clk) mix <= sp8 + sp2 + line + tp;
endmodule

module exelvision_decim (
    input  wire               mclk,
    input  wire signed [15:0] d,
    input  wire               sample_en,        // one mclk in 256
    output reg  signed [15:0] q = 16'sd0
);
    // two integrators at mclk, two differences at the sample rate; the gain is 256 * 256, and the 32 bits wrap around on the way without harm
    reg [31:0] i1 = 32'd0, i2 = 32'd0, z1 = 32'd0, z2 = 32'd0;
    wire [31:0] c1 = i2 - z1, c2 = c1 - z2;
    always @(posedge mclk) begin
        i1 <= i1 + {{16{d[15]}}, d};
        i2 <= i2 + i1;
        if (sample_en) begin z1 <= i2; z2 <= c1; q <= c2[31:16]; end
    end
endmodule
