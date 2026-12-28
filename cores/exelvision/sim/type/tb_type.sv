// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of typing with the real firmware (T353 S6): the C64 matrix and the USB keyboard -> exelvision_kbd.v -> exelvision_keys.v -> the machine of shaeon/exl100 with the person's
// own ROMs and the Exelbasic cartridge. What counts is what the 7041 hands to the 7020 (the character codes of the mailbox), not a table of ours. The ROMs are not in this
// repository: run.sh takes them from EXL_ROMS. A clock of 14.5 MHz, half the board's, as in the author's bench.
`timescale 1ns / 1ps
module tb_type;
    localparam integer HZ = 14500000;
    reg clk = 1'b0; always #34.483 clk = ~clk;
    reg [3:0] div = 4'd0; reg cen = 1'b0, cpix = 1'b0, reset_n = 1'b0;
    always @(posedge clk) begin div <= div == 4'd5 ? 4'd0 : div + 4'd1; cen <= div == 4'd5; cpix <= div[0]; end

    reg [63:0] m = 64'd0; reg ev = 1'b0; reg [7:0] code = 8'd0;
    wire push, held, busy; wire [5:0] pm, pk, canal;
    exelvision_kbd #(.CLK_HZ(HZ)) kbd (.clk(clk), .rst(!reset_n), .keys(m), .restore(1'b0), .ev(ev), .ev_code(code), .layout(1'b0), .push(push), .push_mod(pm), .push_key(pk), .held(held));
    exelvision_keys #(.CLK_HZ(HZ)) keys (.clk(clk), .rst(!reset_n), .push(push), .push_mod(pm), .push_key(pk), .held(held), .canal(canal), .busy(busy));
    exl100 #(.CLK_HZ(HZ), .VOZ(0), .ROM20_INIT("rom20.hex"), .ROM41_INIT("rom41.hex"), .CART_INIT("cart.hex")) mach (
        .clk(clk), .cen_cpu(cen), .cen_pix(cpix), .reset_n(reset_n), .ld_wr(1'b0), .canal_kb(canal), .canal_joy1(6'd63), .cas_in(1'b0),
        .voz_activa(1'b0), .exeltel(1'b0), .xt_wr(1'b0), .memoire_activa(1'b0), .cros_wr(1'b0), .xt_cartucho(1'b0), .mram2_we(1'b0), .k7_wr(1'b0), .k7_play(1'b0), .k7_rewind(1'b0),
        .vozrom_wr(1'b0), .vsm_mem_ack(1'b0), .raton_activo(1'b0), .ps2_raton_stb(1'b0), .modem_rxd(1'b1), .modem_portadora(1'b0), .modem_vel(2'd0), .prn_cts(1'b1),
        .disco_activo(1'b0), .img_mounted(2'b00), .img_wp(1'b0), .sd_ack(1'b0), .sd_dout_strobe(1'b0), .mem_ack(1'b0), .k7_mem_ack(1'b0));

    // the mailbox 7041 -> 7020: 01 and then the character, or 04 for "released"; a character again without a release is the machine's repeat
    reg b6 = 1'b0; reg [7:0] prev = 8'd0, lastc = 8'd0; reg on = 1'b0; string got = "";
    always @(posedge clk) begin
        b6 <= mach.pb41[6];
        if (on && !b6 && mach.pb41[6]) begin
            prev <= mach.pc41_out;
            if (prev == 8'h01) begin
                if (mach.pc41_out == 8'h04) lastc <= 8'd0;
                else if ((mach.pc41_out[7:4] != 4'h8 || mach.pc41_out == 8'h83) && mach.pc41_out != lastc) begin lastc <= mach.pc41_out; got = {got, $sformatf("%02x ", mach.pc41_out)}; end
            end
        end
    end
    task ms(input integer n); repeat (n) #1000000; endtask
    task usb(input rel, input [6:0] c); begin @(posedge clk); code <= {rel, c}; ev <= 1'b1; @(posedge clk); ev <= 1'b0; repeat (50) @(posedge clk); end endtask
    // one key as a person types it: down for d ms, then g ms to the next; with SHIFT it is held from 40 ms before; `early`: SHIFT is let go before the key
    task c64(input integer k, input sh, input early, input integer d, input integer g);
        begin
            if (sh) begin m[15] = 1'b1; ms(40); end
            m[k] = 1'b1; ms(d);
            if (early) begin m[15] = 1'b0; ms(30); m[k] = 1'b0; end else begin m[k] = 1'b0; if (sh) begin ms(30); m[15] = 1'b0; end end
            ms(g);
        end
    endtask
    task us(input [6:0] k, input sh, input integer d, input integer g);
        begin
            if (sh) begin usb(0, 7'd121); ms(40); end
            usb(0, k); ms(d); usb(1, k);
            if (sh) begin ms(30); usb(1, 7'd121); end
            ms(g);
        end
    endtask
    integer errors = 0;
    task want(input string w, input string what);
        begin
            ms(1500);
            if (got == w) $display("PASS %s: %s", what, got); else begin $display("FAIL %s: got %s, expected %s", what, got, w); errors = errors + 1; end
            got = ""; lastc = 8'd0;
        end
    endtask
    initial begin
        ms(1); reset_n = 1'b1; ms(2400); on = 1'b1;
        // PRINT "AB"C : P R I N T space " A B " C
        c64(41,0,0,80,60); c64(17,0,0,80,60); c64(33,0,0,80,60); c64(39,0,0,80,60); c64(22,0,0,80,60); c64(60,0,0,80,60);
        c64(59,1,0,80,60); c64(10,0,0,80,60); c64(28,0,0,80,60); c64(59,1,1,80,60); c64(20,0,0,80,60);
        want("50 52 49 4e 54 20 22 41 42 22 43 ", "C64 keyboard");
        c64(43,0,0,50,40); c64(53,0,0,50,40); c64(45,0,0,50,40); c64(44,0,0,50,40); c64(47,0,0,50,40); c64(47,1,0,50,40);
        want("2d 3d 3a 2e 2c 3c ", "C64 punctuation, short presses");
        // rollover: the next key goes down before the last is up, twice the same key, a long press
        m[10] = 1'b1; ms(50); m[28] = 1'b1; ms(30); m[10] = 1'b0; ms(30); m[20] = 1'b1; ms(20); m[28] = 1'b0; ms(60); m[20] = 1'b0; ms(60);
        c64(18,0,0,60,60); c64(18,0,0,60,60); c64(14,0,0,600,60);
        want("41 42 43 44 44 45 ", "C64 rollover, a double letter, a long press");
        // a USB keyboard, AZERTY by label: a " b ( e-acute e-grave a-grave - ) 1 =
        us(7'h14,0,80,60); us(7'h20,0,80,60); us(7'h05,0,80,60); us(7'h22,0,80,60); us(7'h1F,0,80,60); us(7'h24,0,80,60); us(7'h27,0,80,60); us(7'h23,0,80,60); us(7'h2D,0,80,60);
        us(7'h1E,1,80,60); us(7'h2E,0,80,60);
        want("41 22 42 28 11 10 02 2d 29 31 3d ", "USB keyboard, AZERTY by label");
        // SHIFT + digit by the C64's label: ! " # $ % & ' ( )
        c64(56,1,0,80,60); c64(59,1,0,80,60); c64(8,1,0,80,60); c64(11,1,0,80,60); c64(16,1,0,80,60); c64(19,1,0,80,60); c64(24,1,0,80,60); c64(27,1,0,80,60); c64(32,1,0,80,60);
        want("21 22 23 24 25 26 27 28 29 ", "C64 SHIFT and the digits");
        // SHIFT tapped alone is the EXL's own way: the next letter is a small one, the one after it a capital again
        m[15] = 1'b1; ms(80); m[15] = 1'b0; ms(80); c64(10,0,0,80,60); c64(10,0,0,80,60); m[15] = 1'b1; ms(80); m[15] = 1'b0; ms(80); c64(59,0,0,80,60);
        want("61 41 11 ", "SHIFT tapped, then the key");
        // DEL (#376): the EXL's own takes the character under the cursor, so the C64's DEL and USB Backspace are cursor left (83) and DEL (08)
        c64(10,0,0,80,60); c64(28,0,0,80,60); c64(20,0,0,80,60); c64(0,0,0,80,60); us(7'h2A,0,80,600); us(7'h4C,0,80,600); c64(0,1,0,80,60);
        want("41 42 43 83 08 83 08 08 08 ", "DEL: C64 DEL, USB Backspace, USB Delete, SHIFT + DEL");
        if (errors == 0) $display("ALL PASS"); else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
