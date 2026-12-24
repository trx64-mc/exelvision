// SPDX-License-Identifier: GPL-3.0-or-later
// The EXL135's disk path (T353 S10): the real WD1770 (rtl/exl100/fdc1772.v, as exl135.v instantiates it) against the block provider (rtl/exelvision_disk.v), the DDR2 hub
// (rtl/exelvision_ddr.v) and a model of the host's port c_*. The image is the window's 655,360 bytes, filled here as the app fills it.
//   1  a sector of the image read through the controller is the image's 256 bytes (and they lie at a multiple of 256)
//   2  a sector written through the controller lands in the window, in place, and nowhere else; the block counter has moved
//   3  after a reset of the controller and the provider (the DDR2 model keeps its bytes) the same sector reads back as written
//   4  with the image write protected the controller refuses the write: the window is unchanged
`timescale 1ns / 1ps
module tb_disk;
    reg clk = 1'b0; always #17 clk = ~clk;           // about 29 MHz
    reg ui_clk = 1'b0; always #5 ui_clk = ~ui_clk;
    reg rst = 1'b1;
    reg mounted = 1'b0, wp = 1'b0;
    // ---- the controller
    reg [1:0] acc8 = 2'd0; reg [15:0] a8 = 16'd0; reg cen8 = 1'b0;
    always @(posedge clk) {cen8, a8} <= {1'b0, a8} + 17'd18078;      // 8 MHz of 29 MHz in 1/65536
    reg sel = 1'b0, rw = 1'b1; reg [1:0] addr = 2'd0; reg [7:0] din = 8'd0;
    wire [7:0] dout; wire irq, drq;
    wire [31:0] sd_lba; wire [1:0] sd_rd, sd_wr; wire sd_ack, sd_dout_strobe; wire [8:0] sd_buff_addr; wire [7:0] sd_dout, sd_din;
    wire img_mounted; wire [31:0] img_size;
    fdc1772 #(.CLK_EN(16'd8000), .FD_NUM(2), .MODEL(0), .EXT_MOTOR(1'b0)) fdc (
        .clkcpu(clk), .clk8m_en(cen8), .floppy_drive(2'b10), .floppy_side(1'b0), .floppy_reset(~rst),
        .floppy_step(), .floppy_motor(1'b0), .floppy_ready(), .irq(irq), .drq(drq),
        .cpu_addr(addr), .cpu_sel(sel), .cpu_rw(rw), .cpu_din(din), .cpu_dout(dout),
        .img_type(3'd7), .img_mounted({1'b0, img_mounted}), .img_wp({wp, wp}), .img_ds(1'b1), .img_size(img_size),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_dout(sd_dout), .sd_din(sd_din), .sd_dout_strobe(sd_dout_strobe));
    // ---- the provider, the hub, the port
    wire l_req, l_we, l_ack; wire [22:0] l_line; wire [127:0] l_d, l_q; wire [15:0] writes; wire busy;
    exelvision_disk disk (.clk(clk), .rst(rst), .mounted(mounted), .wp(wp), .img_mounted(img_mounted), .img_size(img_size),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_dout(sd_dout), .sd_dout_strobe(sd_dout_strobe), .sd_din(sd_din),
        .writes(writes), .busy(busy), .l_req(l_req), .l_we(l_we), .l_line(l_line), .l_d(l_d), .l_q(l_q), .l_ack(l_ack));
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en, c_wdf_wren; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask;
    reg [127:0] c_rd_data = 128'd0; reg c_rd_valid = 1'b0;
    reg [7:0] ddr [0:(1<<21)-1];
    integer rdelay = 0, nreads = 0, nwrites = 0; reg [22:0] rline;
    wire [31:0] c_byte = {c_addr, 1'b0} - 32'h02000000;
    exelvision_ddr #(.BASE(32'h02000000)) hub (.clk(clk), .rst(rst),
        .mem_req(1'b0), .mem_we(1'b0), .mem_addr(19'd0), .mem_din(8'd0), .mem_q(), .mem_ack(), .k7_rd(1'b0), .k7_addr(17'd0), .k7_q(), .k7_ack(),
        .vsm_rd(1'b0), .vsm_addr(14'd0), .vsm_q(), .vsm_ack(), .err(),
        .l_req(l_req), .l_we(l_we), .l_line(l_line), .l_d(l_d), .l_q(l_q), .l_ack(l_ack),
        .ui_clk(ui_clk), .ui_rst(1'b0), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_en),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_en), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));
    integer q;
    always @(posedge ui_clk) begin
        c_rd_valid <= 1'b0;
        if (c_en) begin
            if (c_cmd == 3'b000) begin for (q = 0; q < 16; q = q + 1) if (!c_wdf_mask[q]) ddr[c_byte + q] <= c_wdf_data[8*q +: 8]; nwrites = nwrites + 1; end
            else begin rdelay <= 12; rline <= c_byte[26:4]; nreads = nreads + 1; end
        end
        if (rdelay != 0) begin
            rdelay <= rdelay - 1;
            if (rdelay == 1) begin for (q = 0; q < 16; q = q + 1) c_rd_data[8*q +: 8] <= ddr[{rline, 4'd0} + q]; c_rd_valid <= 1'b1; end
        end
    end
    // ---- the CPU side of the controller
    task wr_reg(input [1:0] a, input [7:0] v);
        begin @(posedge clk); sel <= 1'b1; rw <= 1'b0; addr <= a; din <= v; @(posedge clk); @(posedge clk); sel <= 1'b0; rw <= 1'b1; repeat (3) @(posedge clk); end
    endtask
    reg [7:0] rv;
    task rd_reg(input [1:0] a);
        begin @(posedge clk); sel <= 1'b1; rw <= 1'b1; addr <= a; repeat (3) @(posedge clk); rv = dout; sel <= 1'b0; repeat (3) @(posedge clk); end
    endtask
    task wait_idle;
        integer n;
        begin n = 0; rv = 8'h01; while ((rv & 8'h01) && n < 2000000) begin rd_reg(2'd0); n = n + 1; repeat (200) @(posedge clk); end
              if (n >= 2000000) $display("FAIL the controller stays busy"); end
    endtask
    task seek_to(input [7:0] t);
        begin wr_reg(2'd3, t); wr_reg(2'd0, 8'h18); wait_idle; end
    endtask
    reg [7:0] secbuf [0:255];
    integer i, k, errs = 0, off, found;
    task read_sector(input [7:0] t, input [7:0] s);
        integer n;
        begin
            seek_to(t); wr_reg(2'd1, t); wr_reg(2'd2, s); wr_reg(2'd0, 8'h88);
            n = 0;
            while (n < 256 && !irq) begin
                if (drq) begin rd_reg(2'd3); secbuf[n] = rv; n = n + 1; end
                else @(posedge clk);
            end
            wait_idle;
        end
    endtask
    task write_sector(input [7:0] t, input [7:0] s, input [7:0] seed);
        integer n;
        begin
            seek_to(t); wr_reg(2'd1, t); wr_reg(2'd2, s); wr_reg(2'd0, 8'hA8);
            n = 0;
            while (n < 256 && !irq) begin
                if (drq) begin wr_reg(2'd3, seed + n[7:0]); n = n + 1; end
                else @(posedge clk);
            end
            wait_idle;
        end
    endtask
    reg [7:0] refimg [0:(1<<20)-1];
    integer diffs;
    initial begin
        for (i = 0; i < 655360; i = i + 1) begin ddr[32'h0C0000 + i] = (i * 7 + (i >> 8) * 13 + 3) & 255; refimg[i] = ddr[32'h0C0000 + i]; end
        repeat (8) @(posedge clk); rst = 1'b0; mounted = 1'b1; repeat (20) @(posedge clk);
        // 1: read track 2, sector 3
        wr_reg(2'd0, 8'h08); wait_idle;                          // restore
        read_sector(8'd2, 8'd3);
        found = -1;
        for (off = 0; off < 655360; off = off + 256) begin
            k = 1; for (i = 0; i < 256; i = i + 1) if (secbuf[i] !== refimg[off + i]) k = 0;
            if (k && found < 0) found = off;
        end
        if (found >= 0) $display("PASS read: track 2 sector 3 is the image's bytes at %0d", found); else begin $display("FAIL read: the sector is not a slice of the image"); errs = errs + 1; end
        // 2: write track 5, sector 7
        write_sector(8'd5, 8'd7, 8'h40);
        diffs = 0; off = -1;
        for (i = 0; i < 655360; i = i + 1) if (ddr[32'h0C0000 + i] !== refimg[i]) begin diffs = diffs + 1; if (off < 0) off = i; end
        if (diffs >= 240 && diffs <= 256 && off % 256 == 0) $display("PASS write: %0d bytes changed in the window, from offset %0d, blocks written %0d", diffs, off, writes);
        else begin $display("FAIL write: %0d bytes changed, first at %0d", diffs, off); errs = errs + 1; end
        if (writes != 16'd1) begin $display("FAIL the block counter is %0d, not 1", writes); errs = errs + 1; end
        // 3: reset the controller and the provider, read back
        rst = 1'b1; repeat (8) @(posedge clk); rst = 1'b0; mounted = 1'b0; repeat (8) @(posedge clk); mounted = 1'b1; repeat (20) @(posedge clk);
        wr_reg(2'd0, 8'h08); wait_idle;
        read_sector(8'd5, 8'd7);
        k = 1; for (i = 0; i < 256; i = i + 1) if (secbuf[i] !== (8'h40 + i[7:0])) k = 0;
        if (k) $display("PASS after a reset: track 5 sector 7 reads back as written"); else begin $display("FAIL after a reset the sector differs"); errs = errs + 1; end
        // 4: write protect
        wp = 1'b1; repeat (20) @(posedge clk);
        for (i = 0; i < 655360; i = i + 1) refimg[i] = ddr[32'h0C0000 + i];
        write_sector(8'd9, 8'd2, 8'h90);
        diffs = 0; for (i = 0; i < 655360; i = i + 1) if (ddr[32'h0C0000 + i] !== refimg[i]) diffs = diffs + 1;
        if (diffs == 0) $display("PASS write protect: the window is unchanged"); else begin $display("FAIL write protect: %0d bytes changed", diffs); errs = errs + 1; end
        if (errs == 0) $display("ALL PASS"); else $display("FAIL %0d", errs);
        $finish;
    end
    initial begin #(64'd120000000000); $display("FAIL timeout"); $finish; end
endmodule
