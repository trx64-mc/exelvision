// SPDX-License-Identifier: GPL-3.0-or-later
// The key sequencer of the virtual MC14497 (T353 D5). The real keyboard sends one key at a time, and SHIFT, CTL and FCT are keys of their own that count for the next key: the
// person presses and releases them before the key. So every key press here is a job of its own, {modifier or none, key}, and is sent whole, however short the press was:
// the modifier for T_SEND and its release, then the key for T_SEND (longer while the key is held) and its release. Presses that come meanwhile wait in a queue of eight.
// T_SEND holds one frame of exl_ir_tx.v (11 ms); T_GAP holds what that sender needs after a key (3 ms, the frame of channel 62 = released, 60 ms of silence).
// A job with the cursor key LEFT (4) as its "modifier" is the backspace of a PC or C64 keyboard (exelvision_kbd.v): the EXL's DEL takes the character under the cursor, so
// it is LEFT, then DEL. Such a job is not held (a held DEL of the EXL would go on deleting forwards): while the key stays down the whole pair is sent again after T_REP.
// Output: the channel for exl_ir_tx.v (63 = none); busy = a job is on its way (the joystick on the same receiver waits).
`timescale 1ns / 1ps
module exelvision_keys #(
    parameter integer CLK_HZ = 29000000,
    parameter integer SEND_US = 20000,
    parameter integer GAP_US = 80000,
    parameter integer REP_US = 400000
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       push,             // one clock: a press
    input  wire [5:0] push_mod,         // 63: without a modifier
    input  wire [5:0] push_key,
    input  wire       held,             // the key of the last push is still down
    output reg  [5:0] canal = 6'd63,
    output wire       busy
);
    localparam [31:0] T_SEND = (CLK_HZ / 1000000) * SEND_US, T_GAP = (CLK_HZ / 1000000) * GAP_US, T_REP = (CLK_HZ / 1000000) * REP_US;
    localparam [2:0] S_IDLE = 3'd0, S_MOD = 3'd1, S_MGAP = 3'd2, S_KEY = 3'd3, S_GAP = 3'd4, S_REP = 3'd5;
    localparam [5:0] K_LEFT = 6'd4;
    reg [11:0] q [0:7];
    reg [3:0]  wp = 4'd0, rp = 4'd0;
    wire       empty = wp == rp, full = wp == {~rp[3], rp[2:0]};
    wire [11:0] hd = q[rp[2:0]];
    reg [2:0]  s = S_IDLE;
    reg [5:0]  key = 6'd63;
    reg [31:0] t = 32'd0;
    reg        pair = 1'b0, again = 1'b0;        // the job is LEFT + key; it has been repeated already
    assign busy = s != S_IDLE || !empty;
    always @(posedge clk) begin
        if (push && !full) q[wp[2:0]] <= {push_mod, push_key};
        if (rst) begin wp <= 4'd0; rp <= 4'd0; s <= S_IDLE; canal <= 6'd63; t <= 32'd0; end
        else begin
            if (push && !full) wp <= wp + 4'd1;
            if (t != 32'd0) t <= (s == S_REP && (!held || !empty)) ? 32'd0 : t - 32'd1;
            else case (s)
            S_IDLE: if (!empty) begin
                rp <= rp + 4'd1; key <= hd[5:0]; t <= T_SEND; pair <= hd[11:6] == K_LEFT; again <= 1'b0;
                if (hd[11:6] != 6'd63) begin canal <= hd[11:6]; s <= S_MOD; end
                else begin canal <= hd[5:0]; s <= S_KEY; end
            end
            S_MOD:  begin canal <= 6'd63; t <= T_GAP; s <= S_MGAP; end
            S_MGAP: begin canal <= key; t <= T_SEND; s <= S_KEY; end
            S_KEY:  if (pair || !held || !empty) begin canal <= 6'd63; t <= T_GAP; s <= S_GAP; end
            S_GAP:  if (pair && held && empty) begin t <= again ? 32'd0 : T_REP; s <= S_REP; end
                    else s <= S_IDLE;
            S_REP:  if (held && empty) begin canal <= K_LEFT; t <= T_SEND; again <= 1'b1; s <= S_MOD; end
                    else s <= S_IDLE;
            default: s <= S_IDLE;
            endcase
        end
    end
endmodule
