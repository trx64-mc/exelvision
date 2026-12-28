// SPDX-License-Identifier: GPL-3.0-or-later
// The two keyboards (the C64's matrix and the USB keyboard's events) as key presses for the sequencer (exelvision_keys.v, T353 D5).
// A press is the moment a key goes down; the table and the modifiers are read then, so what is let go first (the key or SHIFT) makes no difference.
//   C64: the matrix is looked at every TICK_US (contact bounce); of the keys that went down the lowest index is the press. RESTORE is the EXL's LOCK.
//   USB: {release, HID usage}; the table is read WAIT_US after the event, so a modifier of the same report counts.
// The C64's DEL and a USB keyboard's Backspace, without a modifier, delete to the left: the EXL's DEL takes the character under the cursor (at the end of a line: nothing),
// so they are pushed as LEFT and DEL (exelvision_keys.v). With SHIFT, CTL or FCT they are the EXL's DEL with that modifier; USB Delete (0x4C) is the EXL's DEL.
// A modifier that goes down and up with no key between is sent as a key of its own (the EXL's own way: SHIFT, then the key).
`timescale 1ns / 1ps
module exelvision_kbd #(
    parameter integer CLK_HZ = 29000000,
    parameter integer TICK_US = 5000,
    parameter integer WAIT_US = 1000
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [63:0] keys,            // the C64 matrix, col * 8 + row, in clk
    input  wire        restore,
    input  wire        ev,              // one clock: a USB key event
    input  wire [7:0]  ev_code,         // [7] release, [6:0] the usage, 120 + b the bit b of the modifier byte
    input  wire        layout,          // 0 AZERTY by label, 1 by position
    output reg         push = 1'b0,
    output reg  [5:0]  push_mod = 6'd63,
    output reg  [5:0]  push_key = 6'd63,
    output wire        held
);
    localparam [31:0] T_TICK = (CLK_HZ / 1000000) * TICK_US, T_WAIT = (CLK_HZ / 1000000) * WAIT_US;
    localparam [63:0] MODS = (64'd1 << 15) | (64'd1 << 52) | (64'd1 << 58) | (64'd1 << 61);
    localparam [5:0] K_LEFT = 6'd4, K_DEL = 6'd25;
    localparam [6:0] C_DEL = 7'd0, U_BS = 7'h2A;           // the C64's INST/DEL key; the USB usage Backspace
    function [5:0] modkey(input sh, input ct, input fc); modkey = sh ? 6'd32 : ct ? 6'd8 : fc ? 6'd15 : 6'd63; endfunction

    // ---- the C64 matrix
    reg  [31:0] tick = 32'd0;
    reg  [64:0] now = 65'd0;                                   // bit 64: RESTORE
    wire [64:0] cur = {restore, keys};
    wire [64:0] fresh = cur & ~now & ~{1'b0, MODS};
    reg  [6:0]  c_idx = 7'd0, c_low;
    reg         c_ev = 1'b0;
    integer i;
    always @* begin c_low = 7'd0; for (i = 64; i >= 0; i = i - 1) if (fresh[i]) c_low = i[6:0]; end
    wire [63:0] one = (now[63:0] & MODS) | (c_idx[6] ? 64'd0 : (64'd1 << c_idx[5:0]));
    wire [5:0]  c_key; wire c_shift, c_ctl, c_fct;
    exelvision_c64map c64map (.keys(one), .key(c_key), .shift(c_shift), .ctl(c_ctl), .fct(c_fct));
    wire [5:0]  c_k = c_idx[6] ? 6'd9 : c_key;

    // ---- the USB keyboard
    reg  [7:0]  um = 8'd0;                                     // the modifier byte
    reg  [6:0]  last = 7'd0;
    reg         last_v = 1'b0, u_pend = 1'b0;
    reg  [31:0] u_t = 32'd0;
    wire        u_sh = um[1] | um[5], u_ctl = um[0] | um[4], u_fct = um[2];
    wire [1:0]  plane = um[6] ? 2'd2 : u_sh ? 2'd1 : 2'd0;
    wire [7:0]  ent_w;
    reg  [7:0]  ent = 8'hFF;                                   // {mode[1:0], channel}: the EXL's SHIFT off, on, as the keyboard's; 63 = none
    exelvision_usbmap umap (.layout(layout), .plane(plane), .code(last), .entry(ent_w));
    wire        u_shift = ent[7:6] == 2'd1 || (ent[7:6] == 2'd2 && u_sh);
    wire        u_press = ev && !ev_code[7] && ev_code[6:0] < 7'd120;
    wire        u_fire = u_pend && (u_t == 32'd0 || u_press);

    // ---- a modifier alone
    wire        c_mod = |(now[63:0] & MODS), u_mod = u_sh | u_ctl | u_fct, any_mod = c_mod | u_mod;
    reg         any_d = 1'b0, used = 1'b0;
    reg  [5:0]  alone = 6'd63;
    wire [5:0]  mod_now = modkey(now[15] | now[52] | u_sh, now[58] | u_ctl, now[61] | u_fct);

    reg         src_usb = 1'b0;                                // whose press was the last
    reg         hold_en = 1'b0;                                // it was a key, not a modifier alone
    assign held = hold_en && (src_usb ? last_v : now[c_idx]);
    always @(posedge clk) begin
        push <= 1'b0;
        ent <= ent_w;
        if (rst) begin
            tick <= 32'd0; now <= 65'd0; c_ev <= 1'b0; um <= 8'd0; last_v <= 1'b0; u_pend <= 1'b0; any_d <= 1'b0; used <= 1'b0; src_usb <= 1'b0;
        end else begin
            if (tick == 32'd0) begin
                tick <= T_TICK - 32'd1;
                now <= cur;
                if (|fresh) begin c_idx <= c_low; c_ev <= 1'b1; end
            end else tick <= tick - 32'd1;
            if (u_t != 32'd0) u_t <= u_t - 32'd1;
            if (ev) begin
                if (ev_code[6:3] == 4'hF) um[ev_code[2:0]] <= !ev_code[7];
                else if (ev_code[7]) begin if (last == ev_code[6:0]) last_v <= 1'b0; end
            end
            any_d <= any_mod;
            if (any_mod) alone <= mod_now;
            // one push a clock: USB, the matrix, a modifier alone
            if (u_fire) begin
                u_pend <= 1'b0; src_usb <= 1'b1; hold_en <= 1'b1; used <= 1'b1;
                push <= ent[5:0] != 6'd63; push_key <= ent[5:0];
                push_mod <= (last == U_BS && ent[5:0] == K_DEL && modkey(u_shift, u_ctl, u_fct) == 6'd63) ? K_LEFT : modkey(u_shift, u_ctl, u_fct);
            end else if (c_ev && tick != T_TICK - 32'd1) begin
                c_ev <= 1'b0; src_usb <= 1'b0; hold_en <= 1'b1; used <= 1'b1;
                push <= c_k != 6'd63; push_key <= c_k;
                push_mod <= c_idx[6] ? 6'd63 : (c_idx == C_DEL && modkey(c_shift, c_ctl, c_fct) == 6'd63) ? K_LEFT : modkey(c_shift, c_ctl, c_fct);
            end else if (any_d && !any_mod && !u_pend) begin
                if (!used) begin push <= 1'b1; push_key <= alone; push_mod <= 6'd63; hold_en <= 1'b0; end
            end
            if (!any_mod && !any_d && !u_pend && !c_ev) used <= 1'b0;
            if (u_press) begin last <= ev_code[6:0]; last_v <= 1'b1; u_pend <= 1'b1; u_t <= T_WAIT; end
        end
    end
endmodule
