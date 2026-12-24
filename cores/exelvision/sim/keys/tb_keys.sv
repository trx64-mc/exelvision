// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of the input path of the Exelvision core (T353 D5, D6; scenarios S6 and S7), in four parts:
//   1. the C64 matrix table (rtl/exelvision_c64map.v) against sim/keys/c64map.exp, every key without and with the C64's SHIFT
//   2. the USB tables (rtl/exelvision_usbmap.v) against sim/keys/usbmap.exp, every entry of both layouts
//   3. the key sequencer (rtl/exelvision_keys.v): a modifier is a key of its own for 100 ms before the key, a key alone goes at once, a change of key is a new press
//   4. the whole path in exelvision_machine.v: the app's key events (cmd 3: release, usage), the C64 matrix, the two joysticks with the choice of port, the priorities
// The expected files are written by app/tools/gen_keymaps.py from the same tables as the gateware, so 1 and 2 prove that the generated Verilog is the table; the tables'
// own content (every channel reachable, no channel twice) is checked there and by tests/test_keymaps.py.
// Run: sim/keys/run.sh
`timescale 1ns / 1ps
module tb_keys;
    reg clk = 1'b0; always #17.241 clk = ~clk;
    integer errors = 0, n;

    // ---- 1. the C64 matrix
    reg [63:0] keys = 64'd0;
    wire [5:0] c_key; wire c_shift, c_ctl, c_fct;
    exelvision_c64map c64map (.keys(keys), .key(c_key), .shift(c_shift), .ctl(c_ctl), .fct(c_fct));

    // ---- 2. the USB tables
    reg ul = 1'b0; reg [1:0] up = 2'd0; reg [6:0] uc = 7'd0; wire [7:0] ue;
    exelvision_usbmap umap (.layout(ul), .plane(up), .code(uc), .entry(ue));

    // ---- 3. the sequencer, with a short modifier time (1 ms) to keep the bench short
    reg [5:0] s_key = 6'd63; reg s_shift = 1'b0, s_ctl = 1'b0, s_fct = 1'b0, s_rst = 1'b1; wire [5:0] s_canal;
    exelvision_keys #(.CLK_HZ(29000000), .MOD_MS(1)) seq (.clk(clk), .rst(s_rst), .key(s_key), .shift(s_shift), .ctl(s_ctl), .fct(s_fct), .canal(s_canal));

    // ---- 4. the machine's input path
    reg m_rst = 1'b1;
    reg cmd_v = 1'b0; reg [7:0] cmd = 8'd0; reg [63:0] cmd_d = 64'd0;
    reg [63:0] m_keys = 64'd0; reg m_restore = 1'b0; reg [4:0] j1 = 5'd0, j2 = 5'd0;
    reg ui_clk = 1'b0; always #5 ui_clk = ~ui_clk;
    wire [5:0] canal_key = mach.canal_key, canal_kb = mach.canal_kb, canal_white = mach.canal_white;
    exelvision_machine mach (.clk(clk), .rst(m_rst), .halt(1'b0), .halted(), .cmd_v(cmd_v), .cmd(cmd), .cmd_d(cmd_d), .rsp_v(), .rsp_d(),
        .c64_keys(m_keys), .c64_restore(m_restore), .c64_joy1(j1), .c64_joy2(j2), .dotst(), .rgb565(), .hblank(), .vblank(), .mix(), .frames(), .led_disco(), .k7_marcha(),
        .ddr_err(), .memo_writes(), .ui_clk(ui_clk), .ui_rst(1'b0), .c_addr(), .c_cmd(), .c_en(), .c_rdy(1'b1), .c_wdf_data(), .c_wdf_mask(), .c_wdf_wren(),
        .c_wdf_rdy(1'b1), .c_rd_data(128'd0), .c_rd_valid(1'b0));
    task send(input [7:0] c, input [63:0] d);
        begin @(posedge clk); cmd <= c; cmd_d <= d; cmd_v <= 1'b1; @(posedge clk); cmd_v <= 1'b0; end
    endtask
    task usb(input rel, input [6:0] code);
        begin send(8'd3, {56'd0, rel, code}); repeat (6) @(posedge clk); end
    endtask
    task expect_canal(input [5:0] want, input [8*90-1:0] what);
        begin
            repeat (6) @(posedge clk);
            if (canal_key !== want) begin $display("FAIL: %0s: canal_key = %0d, expected %0d", what, canal_key, want); errors = errors + 1; end
            else $display("PASS %0s: canal %0d", what, canal_key);
        end
    endtask

    integer f, idx, sh, ch, so, li, pl, cd, en, r;
    reg [255:0] line;
    initial begin
        // ---- 1
        f = $fopen("c64map.exp", "r");
        n = 0;
        while (!$feof(f)) begin
            r = $fscanf(f, "%d %d %d %d\n", idx, sh, ch, so);
            if (r == 4) begin
                keys = 64'd0; keys[idx] = 1'b1; if (sh) keys[15] = 1'b1;
                #1;
                if (c_key !== ch[5:0] || c_shift !== so[0]) begin $display("FAIL: C64 key %0d shift %0d: channel %0d shift %0d, expected %0d %0d", idx, sh, c_key, c_shift, ch, so); errors = errors + 1; end
                n = n + 1;
            end
        end
        $fclose(f);
        keys = 64'd0; keys[58] = 1'b1; #1; if (!c_ctl || c_fct) begin $display("FAIL: CTRL"); errors = errors + 1; end
        keys = 64'd0; keys[61] = 1'b1; #1; if (!c_fct || c_ctl) begin $display("FAIL: C="); errors = errors + 1; end
        keys = 64'd0; keys[52] = 1'b1; #1; if (!c_shift || c_key !== 6'd63) begin $display("FAIL: RIGHT SHIFT alone"); errors = errors + 1; end
        keys = 64'd0; #1; if (c_key !== 6'd63 || c_shift) begin $display("FAIL: no key"); errors = errors + 1; end
        $display("PASS C64 matrix: %0d key / shift combinations equal the table, CTRL = CTL, C= = FCT, SHIFT alone is SHIFT", n);
        // ---- 2
        f = $fopen("usbmap.exp", "r");
        n = 0;
        while (!$feof(f)) begin
            r = $fscanf(f, "%d %d %d %d\n", li, pl, cd, en);
            if (r == 4) begin
                ul = li[0]; up = pl[1:0]; uc = cd[6:0]; #1;
                if (ue !== en[7:0]) begin $display("FAIL: USB layout %0d plane %0d usage %0d: entry %02x, expected %02x", li, pl, cd, ue, en); errors = errors + 1; end
                n = n + 1;
            end
        end
        $fclose(f);
        // an entry that is not in the file is no key
        ul = 0; up = 0; uc = 7'd3; #1; if (ue[5:0] !== 6'd63) begin $display("FAIL: usage 3 is a key"); errors = errors + 1; end
        $display("PASS USB tables: %0d entries of AZERTY by label and by position equal the table", n);
        // ---- 3
        repeat (4) @(posedge clk); s_rst = 1'b0; repeat (4) @(posedge clk);
        s_key = 6'd24; repeat (4) @(posedge clk);
        if (s_canal !== 6'd24) begin $display("FAIL: a key alone: %0d", s_canal); errors = errors + 1; end else $display("PASS sequencer: a key alone is sent at once");
        s_key = 6'd63; repeat (4) @(posedge clk);
        if (s_canal !== 6'd63) begin $display("FAIL: release: %0d", s_canal); errors = errors + 1; end else $display("PASS sequencer: a released key frees the channel");
        s_shift = 1'b1; repeat (4) @(posedge clk);
        if (s_canal !== 6'd32) begin $display("FAIL: SHIFT alone: %0d", s_canal); errors = errors + 1; end else $display("PASS sequencer: SHIFT alone is the key 32");
        s_key = 6'd24; repeat (10) @(posedge clk);
        if (s_canal !== 6'd32) begin $display("FAIL: SHIFT first: %0d", s_canal); errors = errors + 1; end
        repeat (29500) @(posedge clk);
        if (s_canal !== 6'd24) begin $display("FAIL: key after the modifier time: %0d", s_canal); errors = errors + 1; end
        else $display("PASS sequencer: SHIFT + A: the modifier as a key of its own, then the key (1 ms in this bench, 100 ms in the core)");
        s_key = 6'd63; repeat (4) @(posedge clk);
        if (s_canal !== 6'd32) begin $display("FAIL: key released while SHIFT is held: %0d", s_canal); errors = errors + 1; end
        s_shift = 1'b0; s_ctl = 1'b1; s_key = 6'd47; repeat (29500) @(posedge clk); repeat (10) @(posedge clk);
        if (s_canal !== 6'd47) begin $display("FAIL: CTL + D: %0d", s_canal); errors = errors + 1; end else $display("PASS sequencer: CTL + D");
        s_key = 6'd33; repeat (10) @(posedge clk);
        if (s_canal !== 6'd8) begin $display("FAIL: a new key under CTL starts with the modifier again: %0d", s_canal); errors = errors + 1; end else $display("PASS sequencer: a change of key is a new press (the modifier goes first again)");
        s_ctl = 1'b0; s_key = 6'd63; repeat (10) @(posedge clk);
        // ---- 4
        repeat (4) @(posedge clk); m_rst = 1'b0; repeat (20) @(posedge clk);
        // the USB keyboard by label: the key at the US Q position is labelled A on an AZERTY keyboard
        usb(0, 7'h14); expect_canal(6'd24, "USB AZERTY: the key labelled A (usage 0x14) is the EXL's A");
        usb(1, 7'h14); expect_canal(6'd63, "USB: released");
        usb(0, 7'h04); expect_canal(6'd56, "USB AZERTY: the key labelled Q (usage 0x04) is the EXL's Q");
        usb(1, 7'h04);
        // the digit row: unshifted the key gives '&', which the EXL types with its SHIFT (key 20); shifted it gives '1', the EXL's key alone
        usb(0, 7'h1E); repeat (6) @(posedge clk);
        if (canal_key !== 6'd32) begin $display("FAIL: '&' needs the EXL's SHIFT first: %0d", canal_key); errors = errors + 1; end else $display("PASS USB AZERTY: the key '&' goes out as SHIFT first");
        repeat (3000000) @(posedge clk);
        if (canal_key !== 6'd20) begin $display("FAIL: '&' after 100 ms: %0d", canal_key); errors = errors + 1; end else $display("PASS USB AZERTY: ... and 100 ms later as the key 20 (the EXL's '1' key with SHIFT = '&')");
        usb(1, 7'h1E);
        usb(0, 7'd121); usb(0, 7'h1E); repeat (6) @(posedge clk);
        if (canal_key !== 6'd20) begin $display("FAIL: SHIFT + the '&' key = '1' is the EXL's key 20 alone: %0d", canal_key); errors = errors + 1; end else $display("PASS USB AZERTY: SHIFT + the '&' key is a '1': the key 20 at once, the SHIFT is not sent");
        usb(1, 7'h1E); usb(1, 7'd121);
        // by position (cfg bit 12): the key at the US '1' position is the EXL's key 20 at once, whatever it is labelled; the letters are the same in both layouts
        send(8'd2, 64'h0000_0000_0000_1000); repeat (6) @(posedge clk);
        usb(0, 7'h1E); expect_canal(6'd20, "USB by position: the key at the US '1' position is the EXL's key 20, no SHIFT");
        usb(1, 7'h1E);
        usb(0, 7'h04); expect_canal(6'd56, "USB by position: the US A position is where the EXL has its Q");
        usb(1, 7'h04);
        send(8'd2, 64'd0); repeat (6) @(posedge clk);
        // reset clears the keys that are down
        usb(0, 7'h14); m_rst = 1'b1; repeat (4) @(posedge clk); m_rst = 1'b0; repeat (20) @(posedge clk);
        expect_canal(6'd63, "a reset of the machine lets go of the keys");
        // the C64 keyboard: the app's keyboard has none down, so the matrix is used; the app's key wins over the matrix
        m_keys = 64'd0; m_keys[10] = 1'b1; repeat (10) @(posedge clk);                       // A (col 1 row 2)
        if (canal_kb !== 6'd24) begin $display("FAIL: C64 A: %0d", canal_kb); errors = errors + 1; end else $display("PASS C64 keyboard: A is the EXL's key 24");
        usb(0, 7'h14); usb(0, 7'h05);                                                         // the app's keys: usage 0x05 = EXL 46 (B)
        repeat (6) @(posedge clk);
        if (canal_kb !== 6'd46) begin $display("FAIL: USB over C64: %0d", canal_kb); errors = errors + 1; end else $display("PASS the app's key wins over the matrix");
        usb(1, 7'h14); usb(1, 7'h05); m_keys = 64'd0;
        m_restore = 1'b1; repeat (10) @(posedge clk);
        if (canal_kb !== 6'd9) begin $display("FAIL: RESTORE is the LOCK key: %0d", canal_kb); errors = errors + 1; end else $display("PASS C64 RESTORE is the EXL's LOCK key (9)");
        m_restore = 1'b0;
        // the joysticks: bit 0 up, 1 down, 2 left, 3 right, 4 fire; the orange one on port 1 goes with the keyboard, the white one on port 2 is the second receiver
        repeat (10) @(posedge clk);
        j1 = 5'b00001; j2 = 5'b00100; repeat (10) @(posedge clk);
        if (canal_kb !== 6'd1 || canal_white !== 6'd4) begin $display("FAIL: joysticks: orange %0d white %0d", canal_kb, canal_white); errors = errors + 1; end
        else $display("PASS joysticks: port 1 up = the orange receiver's key 1, port 2 left = the white receiver's key 4");
        j1 = 5'b10000; j2 = 5'b01000; repeat (10) @(posedge clk);
        if (canal_kb !== 6'd6 || canal_white !== 6'd2) begin $display("FAIL: fire and right: %0d %0d", canal_kb, canal_white); errors = errors + 1; end else $display("PASS joysticks: fire = the space key 6, right = 2");
        j1 = 5'b01001; j2 = 5'b00110; repeat (10) @(posedge clk);
        if (canal_kb !== 6'd33 || canal_white !== 6'd45) begin $display("FAIL: diagonals: %0d %0d", canal_kb, canal_white); errors = errors + 1; end else $display("PASS joysticks: up+right = 33, down+left = 45");
        // the choice of port: cfg bit 6 puts the orange receiver on port 2
        send(8'd2, 64'h0000_0000_0000_0040); repeat (10) @(posedge clk);
        if (canal_kb !== 6'd45 || canal_white !== 6'd33) begin $display("FAIL: swapped: %0d %0d", canal_kb, canal_white); errors = errors + 1; end else $display("PASS joysticks: with cfg bit 6 the orange receiver is on port 2");
        // a key of the keyboard wins over the orange joystick (one receiver)
        usb(0, 7'h14); repeat (6) @(posedge clk);
        if (canal_kb !== 6'd24) begin $display("FAIL: key over joystick: %0d", canal_kb); errors = errors + 1; end else $display("PASS the keyboard's key wins over the orange joystick");
        usb(1, 7'h14);
        if (errors == 0) $display("ALL PASS"); else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
