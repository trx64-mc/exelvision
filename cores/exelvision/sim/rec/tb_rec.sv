// SPDX-License-Identifier: GPL-3.0-or-later
// The tape recorder against the tape player (T353 S9): rtl/exl100/exl_k7.v plays a .k7 file as the FSK of the ROM's write routine, rtl/exelvision_rec.v records the line into a
// model of the line port, and the symbols are written to a file for app/lib/k7dec.h (sim/rec/test_k7dec.cc compares the decoded bytes with the file that was played).
// The clock is 1/10 of the machine's (both modules scale their times with CLK_HZ), so the run is 10 times shorter in clocks.
`timescale 1ns / 1ps
module tb_rec;
    localparam integer CLK_HZ = 2900000;
    reg clk = 1'b0; always #5 clk = ~clk;
    reg rst = 1'b1;
    reg k7_wr = 1'b0; reg [16:0] k7_addr = 17'd0; reg [7:0] k7_data = 8'd0; reg [17:0] k7_len = 18'd0;
    reg play = 1'b0, rewind = 1'b0;
    wire cas, marcha; wire [16:0] pos;
    exl_k7 #(.CLK_HZ(CLK_HZ)) k7 (.clk(clk), .reset_n(~rst), .wr(k7_wr), .addr(k7_addr), .data(k7_data), .len(k7_len), .play(play), .rewind(rewind),
        .cas(cas), .en_marcha(marcha), .posicion(pos), .ext_rd(), .ext_addr(), .ext_q(8'd0), .ext_ack(1'b0));
    reg start = 1'b0, stop = 1'b0;
    wire [20:0] count; wire busy, ovf, l_req, l_we, l_ack; wire [22:0] l_line; wire [127:0] l_d;
    exelvision_rec #(.CLK_HZ(CLK_HZ), .LINES(16384)) rec (.clk(clk), .rst(rst), .cas(cas), .start(start), .stop(stop), .count(count), .armed(), .done(), .busy(busy), .ovf(ovf),
        .l_req(l_req), .l_we(l_we), .l_line(l_line), .l_d(l_d), .l_ack(l_ack));
    // the line port: an answer three clocks after the request, the line kept
    reg [127:0] mem [0:16383];
    reg [1:0] dly = 2'd0; reg ack_r = 1'b0;
    assign l_ack = ack_r;
    always @(posedge clk) begin
        ack_r <= 1'b0;
        if (l_req && !ack_r) begin
            if (dly == 2'd2) begin
                if (!l_we) $display("FAIL the recorder reads");
                mem[l_line - 23'h16000] <= l_d; ack_r <= 1'b1; dly <= 2'd0;
            end else dly <= dly + 2'd1;
        end
    end
    integer fi, n, q, lines, fd, nbytes;
    reg [7:0] b;
    reg [7:0] file [0:131071];
    initial begin
        fd = $fopen("rec_in.k7", "rb");
        nbytes = $fread(file, fd);
        $fclose(fd);
        repeat (4) @(posedge clk);
        rst = 1'b0;
        // load the tape into the player
        for (fi = 0; fi < nbytes; fi = fi + 1) begin
            @(posedge clk); k7_wr <= 1'b1; k7_addr <= fi; k7_data <= file[fi];
        end
        @(posedge clk); k7_wr <= 1'b0; k7_len <= nbytes;
        repeat (4) @(posedge clk);
        @(posedge clk); start <= 1'b1; @(posedge clk); start <= 1'b0;
        @(posedge clk); play <= 1'b1; @(posedge clk); play <= 1'b0;
        // the deck runs until the end of the file, then three milliseconds of silence for the last gap
        wait (marcha == 1'b1);
        wait (marcha == 1'b0);
        repeat (CLK_HZ / 1000 * 8) @(posedge clk);
        @(posedge clk); stop <= 1'b1; @(posedge clk); stop <= 1'b0;
        repeat (4) @(posedge clk);
        wait (busy == 1'b0);
        repeat (4) @(posedge clk);
        lines = (count + 63) / 64;
        $display("recorded %0d symbols in %0d lines, overflow %0d", count, lines, ovf);
        fd = $fopen("rec_out.bin", "wb");
        for (n = 0; n < lines; n = n + 1)
            for (q = 0; q < 16; q = q + 1) begin b = mem[n][8*q +: 8]; $fwrite(fd, "%c", b); end
        $fclose(fd);
        fd = $fopen("rec_out.cnt", "w"); $fwrite(fd, "%0d\n", count); $fclose(fd);
        $finish;
    end
    initial begin #(64'd60000000000); $display("FAIL timeout"); $finish; end
endmodule
