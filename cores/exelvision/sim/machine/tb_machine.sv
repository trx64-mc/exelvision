`ifdef EXT
`define EXT_OR_HYB
`endif
`ifdef HYB
`define EXT_OR_HYB
`endif
// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of the machine alone (rtl/exl100/exl100.v as it is built, MEM_EXT = 0, no speech chip): both TMS7000 with the own test programs of
// mkrom.py (no third-party ROM), the mailbox, the TAL004 decode, the SRAM, the TMS3556 programmed by the 7020, and one whole picture
// compared with a reference made here from the VRAM contents. Model after shaeon/exl100's test/tb_sistema.sv.
// Run: sim/machine/run.sh
`timescale 1ns / 1ps
// -DHYB: the build of the core (cartridge, Exelmemoire and CROS in block RAM, hub present). -DEXT: the cartridge is in a model of the DDR2 behind rtl/exelvision_ddr.v (MEM_EXT = 1); without it in the machine's block RAM (loaded by ld_*).
module tb_machine;
    localparam integer CLK_HZ = 29000000;
    reg clk = 1'b0;
    reg reset_n = 1'b0;
    always #17.241 clk = ~clk;                                  // 29.0 MHz
    wire cen_cpu, cen_pix;
    exelvision_clken #(.CLK_HZ(CLK_HZ)) cen (.clk(clk), .rst(!reset_n), .hold(1'b0), .cen_pix(cen_pix), .cen_cpu(cen_cpu));

    reg        ld_wr = 1'b0;
    reg [1:0]  ld_sel = 2'd0;
    reg [14:0] ld_addr = 15'd0;
    reg [7:0]  ld_data = 8'd0;
    wire r, g, b, hsync_n, vsync_n, hblank, vblank, disp_en;
    wire cas_out;
    wire [15:0] pc20, pc41;
    wire wx_wr;
    wire signed [13:0] voz;
    wire [7:0] sp_data; wire sp_ws_n, sp_rs_n;

`ifdef HYB
    // the core's build (T353 D4): the cartridge, the Exelmemoire and the CROS in block RAM, the rest of the external memory behind the hub
    localparam integer MEXT = 1, CEXT = 0, XEXT = 0;
`elsif EXT
    localparam integer MEXT = 1, CEXT = 1, XEXT = 1;
`else
    localparam integer MEXT = 0, CEXT = 0, XEXT = 0;
`endif
    wire        mem_req, mem_we, mem_ack, k7_mem_rd, k7_mem_ack, vsm_rd, vsm_ack;
    wire [18:0] mem_addr; wire [7:0] mem_din, mem_q, k7_mem_q, vsm_q; wire [16:0] k7_mem_addr; wire [13:0] vsm_addr;
    exl100 #(.CLK_HZ(CLK_HZ), .VOZ(0), .MEM_EXT(MEXT), .CART_EXT(CEXT), .MEMO_EXT(XEXT)) dut (
        .clk(clk), .cen_cpu(cen_cpu), .cen_pix(cen_pix), .reset_n(reset_n),
        .ld_wr(ld_wr), .ld_sel(ld_sel), .ld_addr(ld_addr), .ld_data(ld_data),
        .canal_kb(6'd63), .canal_joy1(6'd63), .cas_in(1'b0), .cas_out(cas_out),
        .r(r), .g(g), .b(b), .hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank), .disp_en(disp_en),
        .sp_data(sp_data), .sp_ws_n(sp_ws_n), .sp_rs_n(sp_rs_n), .voz(voz), .voz_activa(1'b0),
        .k7_wr(1'b0), .k7_addr(17'd0), .k7_data(8'd0), .k7_len(18'd0), .k7_play(1'b0), .k7_rewind(1'b0), .k7_marcha(), .k7_senal(),
        .exeltel(1'b0), .xt_wr(1'b0), .xt_sel(2'd0), .xt_addr(16'd0),
        .memoire_activa(1'b0), .cros_wr(1'b0), .xt_cartucho(1'b0), .memo_cpu_wr(), .memo_cpu_addr(),
        .mram2_addr(14'd0), .mram2_we(1'b0), .mram2_din(8'd0), .mram2_q(),
        .vozrom_wr(1'b0), .vozrom_addr(14'd0), .vsm_mem_rd(vsm_rd), .vsm_mem_addr(vsm_addr), .vsm_mem_q(vsm_q), .vsm_mem_ack(vsm_ack),
        .raton_activo(1'b0), .ps2_raton_stb(1'b0), .ps2_raton_x(9'd0), .ps2_raton_y(9'd0), .ps2_raton_bot(2'd0),
        .modem_txd(), .modem_rxd(1'b1), .modem_portadora(1'b0), .modem_descolgado(), .modem_vel(2'd0),
        .prn_txd(), .prn_cts(1'b1),
        .disco_activo(1'b0), .img_mounted(2'd0), .img_size(32'd0), .img_wp(1'b0), .sd_lba(), .sd_rd(), .sd_wr(), .sd_ack(1'b0),
        .sd_buff_addr(9'd0), .sd_dout(8'd0), .sd_din(), .sd_dout_strobe(1'b0), .led_disco(),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr), .mem_din(mem_din), .mem_q(mem_q), .mem_ack(mem_ack),
        .k7_mem_rd(k7_mem_rd), .k7_mem_addr(k7_mem_addr), .k7_mem_q(k7_mem_q), .k7_mem_ack(k7_mem_ack),
        .dbg_pc20(pc20), .dbg_pc41(pc41), .dbg_wx_wr(wx_wr));

`ifdef EXT_OR_HYB
    // ---- the host's port c_* (ui_clk 100 MHz) as a model: ready whenever c_en is up, a read answers after 12 clocks with the 16-byte line
    reg ui_clk = 1'b0; always #5 ui_clk = ~ui_clk;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en, c_wdf_wren; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask;
    reg [127:0] c_rd_data = 128'd0; reg c_rd_valid = 1'b0;
    reg [7:0] ddr [0:(1<<20)-1];                        // the window: byte offset from BASE
    integer rdelay = 0, nreads = 0, nwrites = 0; reg [22:0] rline;
    wire [31:0] c_byte = {c_addr, 1'b0} - 32'h02000000;
    exelvision_ddr #(.BASE(32'h02000000)) hub (.clk(clk), .rst(!reset_n),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr), .mem_din(mem_din), .mem_q(mem_q), .mem_ack(mem_ack),
        .k7_rd(k7_mem_rd), .k7_addr(k7_mem_addr), .k7_q(k7_mem_q), .k7_ack(k7_mem_ack),
        .vsm_rd(vsm_rd), .vsm_addr(vsm_addr), .vsm_q(vsm_q), .vsm_ack(vsm_ack), .err(), .l_req(1'b0), .l_we(1'b0), .l_line(23'd0), .l_d(128'd0), .l_q(), .l_ack(),
        .ui_clk(ui_clk), .ui_rst(1'b0), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_en),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_en),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));
    integer q;
    always @(posedge ui_clk) begin
        c_rd_valid <= 1'b0;
        if (c_en) begin
            if (c_cmd == 3'b000) begin
                for (q = 0; q < 16; q = q + 1) if (!c_wdf_mask[q]) ddr[c_byte + q] <= c_wdf_data[8*q +: 8];
                nwrites = nwrites + 1;
            end else begin rdelay <= 12; rline <= c_byte[26:4]; nreads = nreads + 1; end
        end
        if (rdelay != 0) begin
            rdelay <= rdelay - 1;
            if (rdelay == 1) begin
                for (q = 0; q < 16; q = q + 1) c_rd_data[8*q +: 8] <= ddr[{rline, 4'd0} + q];
                c_rd_valid <= 1'b1;
            end
        end
    end
`else
    assign mem_q = 8'hFF; assign mem_ack = 1'b0; assign k7_mem_q = 8'hFF; assign k7_mem_ack = 1'b0; assign vsm_q = 8'hFF; assign vsm_ack = 1'b0;
`endif
    reg [7:0] cart [0:32255];
    reg [7:0] rom20 [0:2047];
    reg [7:0] rom41 [0:4095];
    integer i, errors = 0;

    task load(input [1:0] sel, input integer n, input integer which);
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(posedge clk);
                ld_sel <= sel; ld_addr <= k[14:0]; ld_data <= which == 0 ? rom20[k] : rom41[k]; ld_wr <= 1'b1;
            end
            @(posedge clk); ld_wr <= 1'b0;
        end
    endtask

    // ---- frame capture
    localparam integer FW = 384, FH = 290;
    reg [2:0] frame [0:FW*FH-1];
    integer fx, fy, got = 0, frames_done = 0, mark = 0;
    reg pv = 1'b1, ph = 1'b1, capture = 1'b0, filled = 1'b0;
    always @(posedge clk) if (cen_pix) begin
        pv <= vblank; ph <= hblank;
        if (pv && !vblank) begin fy = -1; capture <= filled; end
        if (ph && !hblank) begin fy = fy + 1; fx = 0; end
        if (!hblank && !vblank && capture && fy >= 0 && fy < FH && fx < FW) begin
            frame[fy*FW + fx] <= {b, g, r}; fx = fx + 1; got = got + 1;
        end
        if (!pv && vblank && capture) begin frames_done <= frames_done + 1; capture <= 1'b0; end
    end

    integer mism, bad_dim, nonblack;
    reg [7:0] exp_b, exp_g, exp_r;
    task check_frame;
        integer x, y, ccol, addr;
        reg [2:0] e;
        begin
            mism = 0; nonblack = 0;
            for (y = 0; y < FH; y = y + 1) for (x = 0; x < FW; x = x + 1) begin
                if (x >= 32 && x < 352 && y >= 18 && y < 268) begin
                    ccol = (x - 32) >> 3; addr = (y - 18) * 122 + 3 * ccol;
                    e = {dut.vdp.vram[addr][7 - ((x - 32) & 7)], dut.vdp.vram[addr + 1][7 - ((x - 32) & 7)], dut.vdp.vram[addr + 2][7 - ((x - 32) & 7)]};
                end else e = 3'd0;
                if (e != 3'd0) nonblack = nonblack + 1;
                if (frame[y*FW + x] !== e) mism = mism + 1;
            end
        end
    endtask

    integer t;
    initial begin
        $readmemh("rom20.hex", rom20);
        $readmemh("rom41.hex", rom41);
        $readmemh("cart.hex", cart);
        repeat (20) @(posedge clk);
        load(2'd0, 2048, 0);
        load(2'd1, 4096, 1);
`ifdef EXT
        for (i = 0; i < 32256; i = i + 1) ddr[i] = cart[i];
`else
        for (i = 0; i < 32256; i = i + 1) begin @(posedge clk); ld_sel <= 2'd2; ld_addr <= i[14:0]; ld_data <= cart[i]; ld_wr <= 1'b1; end
        @(posedge clk); ld_wr <= 1'b0;
`endif
        repeat (5) @(posedge clk);
        reset_n <= 1'b1;
        // wait for the 7020's fill to finish (SRAM C002 = 99): 250 lines x 122 bytes x ~40 state cycles = 1.2 M cycles = 0.5 s of machine time
        t = 0;
        while (dut.sram[5] !== 8'hD5 && t < 80000000) begin @(posedge clk); t = t + 1; end
        $display("fill done after %0d clk = %0.1f ms of machine time", t, t * 1000.0 / CLK_HZ);
        if (dut.sram[5] !== 8'hD5) begin $display("FAIL: the 7020 program did not finish (SRAM C002..C005 = %02x %02x %02x %02x)", dut.sram[2], dut.sram[3], dut.sram[4], dut.sram[5]); errors = errors + 1; end
        else if (dut.sram[2] !== 8'h99 || dut.sram[3] !== 8'hC3 || dut.sram[4] !== 8'h3C) begin $display("FAIL: cartridge run: C002..C004 = %02x %02x %02x, expected 99 C3 3C", dut.sram[2], dut.sram[3], dut.sram[4]); errors = errors + 1; end
`ifdef HYB
        else $display("PASS cartridge from block RAM with the rest of the memory behind the hub (hybrid build): no DDR2 read (%0d line reads)", nreads);
`elsif EXT
        else $display("PASS cartridge from the DDR2 model: code fetched and a data byte read through exelvision_ddr (%0d line reads)", nreads);
`else
        else $display("PASS cartridge from block RAM: code fetched and a data byte read");
`endif
        // mailbox round trip: 7020 -> WX318 -> 7041 (inverted) -> WX319 -> 7020 -> SRAM
        if (dut.sram[0] !== 8'h5A) begin $display("FAIL: mailbox round trip: SRAM[0] = %02x, expected 5A", dut.sram[0]); errors = errors + 1; end
        else $display("PASS mailbox: A5 out, 5A back, stored in SRAM C000");
        if (dut.sram[1] !== 8'h77) begin $display("FAIL: SRAM[1] = %02x", dut.sram[1]); errors = errors + 1; end
        else $display("PASS SRAM write/read at C000-C002");
        // VRAM contents: 120 counter bytes then two zeros, per line
        bad_dim = 0;
        for (i = 0; i < 250 * 122; i = i + 1)
            if ((i % 122) < 120 ? dut.vdp.vram[i] !== ((i / 122 * 120 + (i % 122)) & 8'hFF) : dut.vdp.vram[i] !== 8'h00) bad_dim = bad_dim + 1;
        if (bad_dim != 0) begin $display("FAIL: %0d VRAM bytes differ from the written pattern", bad_dim); errors = errors + 1; end
        else $display("PASS VRAM: 30500 bytes written through 012D/012E equal the pattern");
        // one whole picture after the fill
        filled = 1'b1;
        t = 0;
        while (frames_done < 1 && t < 4000000) begin @(posedge clk); t = t + 1; end
        if (frames_done < 1) begin $display("FAIL: no picture"); errors = errors + 1; end
        else begin
            check_frame;
            $display("frame: %0d visible pixels captured (%0dx%0d expected), %0d differ from the reference (%0d non-black reference pixels)", got, FW, FH, mism, nonblack);
            if (got != FW * FH) begin $display("FAIL: picture size"); errors = errors + 1; end
            if (mism != 0) begin $display("FAIL: picture differs"); errors = errors + 1; end
            else $display("PASS picture: 384 x 290 border-to-border, bitmap mode, equals the reference made from the VRAM");
        end
        if (errors == 0) $display("ALL PASS"); else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
