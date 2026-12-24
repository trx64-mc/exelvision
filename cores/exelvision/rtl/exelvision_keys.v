// SPDX-License-Identifier: GPL-3.0-or-later
// The key sequencer of the virtual MC14497 (T353 D5). The real keyboard sends one key at a time: a key typed with SHIFT, CTL or FCT is the modifier
// as a key of its own, about 100 ms, and then the key (the rule of shaeon/exl100's exl_ps2.v, GPL-3.0-or-later, written again for state input).
// Input: the key now wanted (63 = none) and the three modifiers; SHIFT wins over CTL and CTL over FCT when several are down (one at a time, the
// original's rule). Output: the channel for exl_ir_tx.v: the modifier alone while only it is down, the modifier and after T_MOD the key, the key alone.
// A key that changes to another key is a new press (the modifier goes first again); a released key frees the channel at once.
`timescale 1ns / 1ps
module exelvision_keys #(
    parameter integer CLK_HZ = 29000000,
    parameter integer MOD_MS = 100
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [5:0] key,
    input  wire       shift,
    input  wire       ctl,
    input  wire       fct,
    output reg  [5:0] canal = 6'd63
);
    localparam [31:0] T_MOD = (CLK_HZ / 1000) * MOD_MS;
    wire [5:0] mod = shift ? 6'd32 : ctl ? 6'd8 : fct ? 6'd15 : 6'd63;
    localparam [1:0] S_IDLE = 2'd0, S_MOD = 2'd1, S_KEY = 2'd2;
    reg [1:0]  s = S_IDLE;
    reg [5:0]  sent = 6'd63;
    reg [31:0] t = 32'd0;
    always @(posedge clk) begin
        if (rst) begin
            s <= S_IDLE; canal <= 6'd63; sent <= 6'd63; t <= 32'd0;
        end else case (s)
        S_IDLE: begin
            if (key == 6'd63) canal <= mod;
            else if (mod == 6'd63) begin canal <= key; sent <= key; s <= S_KEY; end
            else begin canal <= mod; sent <= key; t <= T_MOD; s <= S_MOD; end
        end
        S_MOD: begin
            if (key != sent) s <= S_IDLE;
            else if (t == 32'd0) begin canal <= key; s <= S_KEY; end
            else t <= t - 32'd1;
        end
        default: begin   // S_KEY
            if (key != sent) begin canal <= 6'd63; s <= S_IDLE; end
        end
        endcase
    end
endmodule
