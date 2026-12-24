// SPDX-License-Identifier: GPL-3.0-or-later
// The machine of the Exelvision core on its own clock (T353 D3, D4, D5, D6, D10): everything that runs on the 29.0 MHz of exelvision_pll.
//   exelvision_clken   the dot clock 7.25 MHz and the state clock 2.4576 MHz
//   exl100             the machine of shaeon/exl100 (rtl/exl100/), built as the core builds it: the cartridge (32 KB), the Exelmemoire RAM (16 KB) and the
//                      CROS (8 KB) in block RAM, everything else of the external memory (EXL135 RAM, the Exeltel system ROM 64 KB, the speech ROM 16 KB, the
//                      tape 128 KB) in the DDR2 behind exelvision_ddr
//   exelvision_keys    the key sequencer; exelvision_c64map the C64 matrix -> EXL key
// What the register block sends over the word crossing (exelvision_xfer) arrives here as `cmd_v`, `cmd` and `cmd_d` and is decoded below:
//   1 LD    load a ROM into the machine: cmd_d[26:24] sel, [23:8] address, [7:0] byte. sel 0 ROM 7020 (2 KB), 1 ROM 7041 (4 KB), 2 cartridge (32 KB),
//           3 CROS (8 KB), 4 ROM of the 7040 (4 KB), 5 ROM of the 7042 (4 KB). (The Exeltel system ROM and the speech ROM are the DDR2's: the app writes them.)
//   2 CFG   the configuration word (below), static
//   3 KEY   a key event of the USB keyboard (the app's rawkeys): [7] release, [6:0] the HID usage, or 120 + the bit of the modifier byte
//   4 K7    the tape deck's buttons, one pulse each: [0] play / pause, [1] rewind, [2] start the recorder, [3] stop it
//   6 MOUSE the Exelmouse: [8:0] x, [17:9] y (signed, right and up positive), [19:18] buttons
//   5 MEMO  the Exelmemoire RAM through its second port: [24] write, [23:8] address, [7:0] byte; the answer (rsp_v, rsp_d) is the byte read (or just done)
// The configuration word: 0 Exeltel, 1 Exelmemoire, 2 EXL135, 3 mouse, 4 speech chip, 5 tape sound, 6 orange joystick on port 2, 7 cartridge slot of the Exeltel,
// 9:8 modem speed, 10 carrier, 11 printer ready, 12 USB keyboard by position (0: AZERTY by label), 16 a disk image is in the window, 17 it is write protected,
// 49:32 tape length in bytes.
`timescale 1ns / 1ps
module exelvision_machine #(
    parameter integer CLK_HZ = 29000000,
    parameter [31:0]  BASE   = 32'h02000000
) (
    input  wire         clk,
    input  wire         rst,                // the machine's reset, synchronous to clk (PLL not locked, or held by the app)
    input  wire         halt,               // Freeze: the machine's two clocks stop
    output wire         halted,
    // the register block's words
    input  wire         cmd_v,
    input  wire [7:0]   cmd,
    input  wire [63:0]  cmd_d,
    output reg          rsp_v = 1'b0,
    output reg  [7:0]   rsp_d = 8'd0,
    // the host's keyboard and joysticks, each bit registered in sys_clk by the caller (two flops of clk here, then a value counts when two samples agree)
    input  wire [63:0]  keys_in,
    input  wire [11:0]  joy_in,                 // {restore, 0, joy2, joy1}
    // picture
    output wire         dotst,              // the dot clock enable
    output wire [15:0]  rgb565,
    output wire         hblank,
    output wire         vblank,
    // sound: the speech chip, the cassette line and the tape, mixed (signed 16 bit)
    output reg  signed [15:0] mix = 16'sd0,
    // status
    output reg  [31:0]  frames = 32'd0,
    output wire         led_disco,
    output wire         k7_marcha,
    output wire         ddr_err,
    output reg  [15:0]  memo_writes = 16'd0,
    output wire [20:0]  rec_count,              // tape recorder: symbols so far, still busy, window full
    output wire         rec_busy,
    output wire         rec_ovf,
    output wire [15:0]  disk_writes,            // EXL135: blocks written to the image so far (wraps), a block on its way
    output wire         disk_busy,
    // the host's DDR2 port c_* (ui_clk)
    input  wire         ui_clk,
    input  wire         ui_rst,
    output wire [26:0]  c_addr,
    output wire [2:0]   c_cmd,
    output wire         c_en,
    input  wire         c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire         c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid
);
    wire reset_n = ~rst;

    // ---------------------------------------------------------------- the clocks; Freeze stops both
    wire cen_pix_f, cen_cpu_f;
    reg  halt_q = 1'b0;
    always @(posedge clk) halt_q <= halt;
    exelvision_clken #(.CLK_HZ(CLK_HZ)) cen (.clk(clk), .rst(rst), .hold(halt_q), .cen_pix(cen_pix_f), .cen_cpu(cen_cpu_f));
    assign halted = halt_q;
    assign dotst = cen_pix_f;

    // ---------------------------------------------------------------- the words of the register block
    reg  [63:0] cfg = 64'd0;
    reg  [127:0] down = 128'd0;           // the USB keys that are down: bit n = the usage n; 120 + b = bit b of the modifier byte
    reg  [6:0]  last = 7'd0;
    reg         last_v = 1'b0;
    reg         k7_play = 1'b0, k7_rew = 1'b0, rec_start = 1'b0, rec_stop = 1'b0, ms_stb = 1'b0;
    reg  [8:0]  ms_x = 9'd0, ms_y = 9'd0;
    reg  [1:0]  ms_b = 2'd0;
    reg         ld_wr = 1'b0, cros_wr = 1'b0, xt_wr = 1'b0;
    reg  [1:0]  ld_sel = 2'd0, xt_sel = 2'd0;
    reg  [15:0] ld_addr = 16'd0;
    reg  [7:0]  ld_data = 8'd0;
    reg  [13:0] m2_addr = 14'd0;
    reg         m2_we = 1'b0;
    reg  [7:0]  m2_din = 8'd0;
    reg  [2:0]  m2_wait = 3'd0;
    wire [7:0]  m2_q;
    always @(posedge clk) begin
        if (rst) begin down <= 128'd0; last_v <= 1'b0; end
        ld_wr <= 1'b0; cros_wr <= 1'b0; xt_wr <= 1'b0; k7_play <= 1'b0; k7_rew <= 1'b0; rec_start <= 1'b0; rec_stop <= 1'b0; ms_stb <= 1'b0; m2_we <= 1'b0; rsp_v <= 1'b0;
        if (cmd_v) case (cmd)
            8'd1: begin
                ld_addr <= cmd_d[23:8]; ld_data <= cmd_d[7:0];
                case (cmd_d[26:24])
                    3'd0, 3'd1, 3'd2: begin ld_sel <= cmd_d[25:24]; ld_wr <= 1'b1; end
                    3'd3: cros_wr <= 1'b1;
                    3'd4: begin xt_sel <= 2'd0; xt_wr <= 1'b1; end
                    3'd5: begin xt_sel <= 2'd1; xt_wr <= 1'b1; end
                    default: ;
                endcase
            end
            8'd2: cfg <= cmd_d;
            8'd3: begin
                down[cmd_d[6:0]] <= !cmd_d[7];
                if (cmd_d[7]) begin if (last_v && last == cmd_d[6:0]) last_v <= 1'b0; end
                else if (cmd_d[6:0] < 7'd120) begin last <= cmd_d[6:0]; last_v <= 1'b1; end
            end
            8'd4: begin k7_play <= cmd_d[0]; k7_rew <= cmd_d[1]; rec_start <= cmd_d[2]; rec_stop <= cmd_d[3]; end
            8'd6: begin ms_x <= cmd_d[8:0]; ms_y <= cmd_d[17:9]; ms_b <= cmd_d[19:18]; ms_stb <= 1'b1; end
            8'd5: begin m2_addr <= cmd_d[21:8]; m2_din <= cmd_d[7:0]; m2_we <= cmd_d[24]; m2_wait <= 3'd3; end
            default: ;
        endcase
        // the second port's read data is valid two clocks after the address; answer once
        if (m2_wait != 3'd0) begin
            m2_wait <= m2_wait - 3'd1;
            if (m2_wait == 3'd1) begin rsp_v <= 1'b1; rsp_d <= m2_q; end
        end
    end
    wire        exeltel = cfg[0], memoire = cfg[1], disco = cfg[2], raton = cfg[3], voz_on = cfg[4], tape_snd = cfg[5], orange_p2 = cfg[6], xt_cart = cfg[7];
    wire [1:0]  modem_vel = cfg[9:8];
    wire        modem_dcd = cfg[10], prn_ready = cfg[11];
    wire [17:0] k7_len = cfg[49:32];
    wire        disk_mounted = cfg[16], disk_wp = cfg[17];

    // ---------------------------------------------------------------- keyboard and joysticks
    // the matrix bits are independent of each other: one bit caught between two states is a bounce, and a value is taken only when two samples in a row agree
    (* ASYNC_REG = "TRUE" *) reg [63:0] k_a = 64'd0, k_b = 64'd0;
    (* ASYNC_REG = "TRUE" *) reg [11:0] j_a = 12'd0, j_b = 12'd0;
    reg [63:0] k_c = 64'd0, k_q = 64'd0;
    reg [11:0] j_c = 12'd0, j_q = 12'd0;
    always @(posedge clk) begin
        k_a <= keys_in; k_b <= k_a; k_c <= k_b; if (k_b == k_c) k_q <= k_c;
        j_a <= joy_in;  j_b <= j_a; j_c <= j_b; if (j_b == j_c) j_q <= j_c;
    end
    wire [5:0] c_key; wire c_shift, c_ctl, c_fct;
    exelvision_c64map c64map (.keys(k_q), .key(c_key), .shift(c_shift), .ctl(c_ctl), .fct(c_fct));
    // the USB keyboard: the key last pressed and the modifiers; the layout (cfg bit 12: 0 AZERTY by label, 1 by position) and the plane (plain, SHIFT, AltGr)
    // give the EXL key and what the EXL's SHIFT must be (0 off, 1 on, 2 as the keyboard's)
    wire        k_shift = down[121] | down[125], k_ctl = down[120] | down[124], k_alt = down[122], k_altgr = down[126];
    wire [1:0]  plane = k_altgr ? 2'd2 : k_shift ? 2'd1 : 2'd0;
    reg  [7:0]  ent = 8'hC0;
    wire [7:0]  ent_w;
    exelvision_usbmap umap (.layout(cfg[12]), .plane(plane), .code(last), .entry(ent_w));
    always @(posedge clk) ent <= last_v ? ent_w : 8'hFF;           // {mode[1:0], channel[5:0]}; 63 = none
    wire [5:0]  u_key = ent[5:0];
    wire        u_shift = (ent[7:6] == 2'd1) || (ent[7:6] == 2'd2 && k_shift) || (u_key == 6'd63 && k_shift);
    wire        u_ctl = k_ctl, u_fct = k_alt;
    // the app's keyboard first, the C64's when the app's has no key and no modifier; RESTORE is the LOCK key
    wire        u_any = (u_key != 6'd63) || k_shift || k_ctl || k_alt;
    wire [5:0]  w_key = u_any ? u_key : (c_key != 6'd63) ? c_key : j_q[11] ? 6'd9 : 6'd63;
    wire        w_shift = u_any ? u_shift : c_shift, w_ctl = u_any ? u_ctl : c_ctl, w_fct = u_any ? u_fct : c_fct;
    wire [5:0]  canal_key;
    exelvision_keys #(.CLK_HZ(CLK_HZ)) keys (.clk(clk), .rst(rst), .key(w_key), .shift(w_shift), .ctl(w_ctl), .fct(w_fct), .canal(canal_key));
    // joystick bits: 0 up, 1 down, 2 left, 3 right, 4 fire; fire is the space bar (channel 6), the diagonals are the channels of the source core
    function [5:0] canal_joy(input [4:0] j);
        casez ({j[4], j[0], j[1], j[2], j[3]})       // fire, up, down, left, right
            5'b1????: canal_joy = 6'd6;
            5'b01??1: canal_joy = 6'd33;             // up + right
            5'b0?1?1: canal_joy = 6'd34;             // down + right
            5'b01?1?: canal_joy = 6'd36;             // up + left
            5'b0?11?: canal_joy = 6'd45;             // down + left
            5'b01???: canal_joy = 6'd1;
            5'b0???1: canal_joy = 6'd2;
            5'b0?1??: canal_joy = 6'd3;
            5'b0??1?: canal_joy = 6'd4;
            default:  canal_joy = 6'd63;
        endcase
    endfunction
    wire [5:0] cj1 = canal_joy(j_q[4:0]), cj2 = canal_joy(j_q[9:5]);
    wire [5:0] canal_orange = orange_p2 ? cj2 : cj1;
    wire [5:0] canal_white  = orange_p2 ? cj1 : cj2;
    wire [5:0] canal_kb = (canal_key != 6'd63) ? canal_key : canal_orange;

    // ---------------------------------------------------------------- the machine
    wire        mem_req, mem_we, mem_ack, k7_mem_rd, k7_mem_ack, vsm_rd, vsm_ack;
    wire [18:0] mem_addr; wire [7:0] mem_din, mem_q, k7_mem_q, vsm_q; wire [16:0] k7_mem_addr; wire [13:0] vsm_addr;
    wire        r, g, b, hsync_n, vsync_n, disp_en, cas_out, k7_senal, memo_cpu_wr;
    wire signed [13:0] voz;
    wire        dk_mounted, sd_ack, sd_dout_strobe;
    wire [31:0] dk_size, sd_lba;
    wire [1:0]  sd_rd, sd_wr;
    wire [8:0]  sd_buff_addr;
    wire [7:0]  sd_dout, sd_din;
    exl100 #(.CLK_HZ(CLK_HZ), .VOZ(1), .MEM_EXT(1), .CART_EXT(0), .MEMO_EXT(0)) mach (
        .clk(clk), .cen_cpu(cen_cpu_f), .cen_pix(cen_pix_f), .reset_n(reset_n),
        .ld_wr(ld_wr), .ld_sel(ld_sel), .ld_addr(ld_addr[14:0]), .ld_data(ld_data),
        .canal_kb(canal_kb), .canal_joy1(canal_white), .cas_in(1'b0), .cas_out(cas_out),
        .r(r), .g(g), .b(b), .hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank), .disp_en(disp_en),
        .sp_data(), .sp_ws_n(), .sp_rs_n(), .voz(voz), .voz_activa(voz_on),
        .k7_wr(1'b0), .k7_addr(17'd0), .k7_data(8'd0), .k7_len(k7_len), .k7_play(k7_play), .k7_rewind(k7_rew), .k7_marcha(k7_marcha), .k7_senal(k7_senal),
        .exeltel(exeltel), .xt_wr(xt_wr), .xt_sel(xt_sel), .xt_addr(ld_addr),
        .memoire_activa(memoire), .cros_wr(cros_wr), .xt_cartucho(xt_cart), .memo_cpu_wr(memo_cpu_wr), .memo_cpu_addr(),
        .mram2_addr(m2_addr), .mram2_we(m2_we), .mram2_din(m2_din), .mram2_q(m2_q),
        .vozrom_wr(1'b0), .vozrom_addr(14'd0), .vsm_mem_rd(vsm_rd), .vsm_mem_addr(vsm_addr), .vsm_mem_q(vsm_q), .vsm_mem_ack(vsm_ack),
        .raton_activo(raton), .ps2_raton_stb(ms_stb), .ps2_raton_x(ms_x), .ps2_raton_y(ms_y), .ps2_raton_bot(ms_b),
        .modem_txd(), .modem_rxd(1'b1), .modem_portadora(modem_dcd), .modem_descolgado(), .modem_vel(modem_vel),
        .prn_txd(), .prn_cts(prn_ready),
        .disco_activo(disco), .img_mounted({1'b0, dk_mounted}), .img_size(dk_size), .img_wp(disk_wp), .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
        .sd_buff_addr(sd_buff_addr), .sd_dout(sd_dout), .sd_din(sd_din), .sd_dout_strobe(sd_dout_strobe), .led_disco(led_disco),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr), .mem_din(mem_din), .mem_q(mem_q), .mem_ack(mem_ack),
        .k7_mem_rd(k7_mem_rd), .k7_mem_addr(k7_mem_addr), .k7_mem_q(k7_mem_q), .k7_mem_ack(k7_mem_ack),
        .dbg_pc20(), .dbg_pc41(), .dbg_wx_wr());

    // ---------------------------------------------------------------- the tape recorder and the disk, one line port into the DDR2 (the disk first)
    wire        d_req, d_we, d_ack, r_req, r_we, r_ack;
    wire [22:0] d_line, r_line;
    wire [127:0] d_d, r_d, l_q;
    exelvision_rec #(.CLK_HZ(CLK_HZ)) rec (.clk(clk), .rst(rst), .cas(cas_out), .start(rec_start), .stop(rec_stop), .count(rec_count), .armed(), .done(), .busy(rec_busy), .ovf(rec_ovf),
        .l_req(r_req), .l_we(r_we), .l_line(r_line), .l_d(r_d), .l_ack(r_ack));
    exelvision_disk disk (.clk(clk), .rst(rst), .mounted(disk_mounted), .wp(disk_wp), .img_mounted(dk_mounted), .img_size(dk_size),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_dout(sd_dout), .sd_dout_strobe(sd_dout_strobe), .sd_din(sd_din),
        .writes(disk_writes), .busy(disk_busy), .l_req(d_req), .l_we(d_we), .l_line(d_line), .l_d(d_d), .l_q(l_q), .l_ack(d_ack));
    reg gr_d = 1'b0, gr_r = 1'b0;
    always @(posedge clk) begin
        if (rst) begin gr_d <= 1'b0; gr_r <= 1'b0; end
        else if (!gr_d && !gr_r) begin if (d_req) gr_d <= 1'b1; else if (r_req) gr_r <= 1'b1; end
        else if ((gr_d && !d_req) || (gr_r && !r_req)) begin gr_d <= 1'b0; gr_r <= 1'b0; end
    end
    wire        l_ack;
    wire        l_req = (gr_d & d_req) | (gr_r & r_req);
    wire        l_we = gr_d ? d_we : r_we;
    wire [22:0] l_line = gr_d ? d_line : r_line;
    wire [127:0] l_d = gr_d ? d_d : r_d;
    assign d_ack = l_ack & gr_d;
    assign r_ack = l_ack & gr_r;

    exelvision_ddr #(.BASE(BASE)) hub (
        .clk(clk), .rst(rst),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr), .mem_din(mem_din), .mem_q(mem_q), .mem_ack(mem_ack),
        .k7_rd(k7_mem_rd), .k7_addr(k7_mem_addr), .k7_q(k7_mem_q), .k7_ack(k7_mem_ack),
        .vsm_rd(vsm_rd), .vsm_addr(vsm_addr), .vsm_q(vsm_q), .vsm_ack(vsm_ack), .err(ddr_err),
        .l_req(l_req), .l_we(l_we), .l_line(l_line), .l_d(l_d), .l_q(l_q), .l_ack(l_ack),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));

    // ---------------------------------------------------------------- picture: three bits of colour, full intensity
    assign rgb565 = {{5{r}}, {6{g}}, {5{b}}};

    // ---------------------------------------------------------------- sound: the speech chip, the cassette line (the start-up tune is played on it) and, lower, the tape
    // (the mix of shaeon/exl100's exl100_top.sv: {voz, 0} + cas_out +-6144 + the tape +-1536 while it runs and "Tape sound" is on)
    always @(posedge clk) begin
        mix <= {voz[13], voz, 1'b0} + (cas_out ? 16'sd6144 : -16'sd6144) + ((tape_snd && k7_marcha) ? (k7_senal ? 16'sd1536 : -16'sd1536) : 16'sd0);
    end

    // ---------------------------------------------------------------- counters for the status
    reg vb_d = 1'b1;
    always @(posedge clk) begin
        if (rst) begin frames <= 32'd0; vb_d <= 1'b1; end
        else if (cen_pix_f) begin
            vb_d <= vblank;
            if (vb_d && !vblank) frames <= frames + 32'd1;
        end
        if (memo_cpu_wr) memo_writes <= memo_writes + 16'd1;
    end
endmodule
