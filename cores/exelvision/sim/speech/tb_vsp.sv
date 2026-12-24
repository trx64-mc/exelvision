// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of the speech chip (T353 D10, scenario S5): rtl/exl100/TMS5220.vhd, turned into Verilog by GHDL (--synth, see run.sh), fed as the TMS7041 feeds it: reset (70),
// speak external (60), 16 bytes, then 8 more after each /INT. The speech is a stream of our own (gen_lpc.py, no third-party speech data).
// Checks: /INT comes, the chip talks (non-zero samples on O_SPKR, both signs), TS (status bit 7) is 0 again after the stop frame, nothing waits for ever.
`timescale 1ns / 1ps
module tb_vsp;
    reg clk = 1'b0; always #17.241 clk = ~clk;                 // 29.0 MHz
    reg wsn = 1'b1, rsn = 1'b1; reg [7:0] dbus = 8'd0;
    wire [7:0] dout; wire rdyn, intn; wire signed [13:0] spkr;
    reg [5:0] dv = 6'd0; reg ena = 1'b0;                       // 640 kHz: one in 45
    always @(posedge clk) begin dv <= (dv == 6'd44) ? 6'd0 : dv + 6'd1; ena <= (dv == 6'd44); end
    TMS5220 vsp (.I_OSC(clk), .I_ENA(ena), .I_WSn(wsn), .I_RSn(rsn), .I_DATA(1'b0), .I_TEST(1'b0), .I_DBUS(dbus),
        .O_DBUS(dout), .O_RDYn(rdyn), .O_INTn(intn), .O_M0(), .O_M1(), .O_ADD8(), .O_ADD4(), .O_ADD2(), .O_ADD1(), .O_ROMCLK(), .O_T11(), .O_IO(), .O_PRMOUT(), .O_SPKR(spkr));
    reg [7:0] data [0:1023];
    integer i, pos = 0, nbytes, nint = 0, nz = 0, npos = 0, nneg = 0, ints_seen = 0, waited, errors = 0;
    reg signed [13:0] sp_q = 14'sd0; reg [7:0] st;
    always @(posedge clk) begin
        sp_q <= spkr;
        if (spkr != sp_q) begin nz = nz + 1; if (spkr > 0) npos = npos + 1; if (spkr < 0) nneg = nneg + 1; end
    end
    task wr(input [7:0] b);
        begin
            dbus = b; wsn = 1'b0; repeat (20) @(posedge clk);
            waited = 0; while (rdyn && waited < 100000) begin @(posedge clk); waited = waited + 1; end
            repeat (400) @(posedge clk); wsn = 1'b1; repeat (1300) @(posedge clk);
        end
    endtask
    task rdst;
        begin rsn = 1'b0; repeat (400) @(posedge clk); st = dout; rsn = 1'b1; repeat (1300) @(posedge clk); end
    endtask
    initial begin
        $readmemh("lpc.hex", data);
        nbytes = 0; while (nbytes < 1024 && data[nbytes] !== 8'hxx) nbytes = nbytes + 1;
        repeat (200) @(posedge clk);
        wr(8'h70); wr(8'h60);
        for (i = 0; i < 16; i = i + 1) begin wr(data[pos]); pos = pos + 1; end
        // the rest of the stream, 8 bytes at each /INT
        while (pos < 90) begin
            waited = 0; while (intn && waited < 3000000) begin @(posedge clk); waited = waited + 1; end
            if (intn) begin $display("FAIL: no /INT after %0d bytes", pos); errors = errors + 1; pos = 1000; end
            else begin
                nint = nint + 1; rdst;
                for (i = 0; i < 8; i = i + 1) begin wr(data[pos]); pos = pos + 1; end
            end
        end
        // let it speak to the end: TS (bit 7 of the status) goes to 0 at the stop frame
        waited = 0; st = 8'hFF;
        while (st[7] && waited < 300) begin repeat (100000) @(posedge clk); rdst; waited = waited + 1; end
        $display("speech: %0d /INT, %0d changes of the sample (%0d positive, %0d negative), TS = %0d after %0d x 3.4 ms", nint, nz, npos, nneg, st[7], waited);
        if (nint < 2) begin $display("FAIL: /INT"); errors = errors + 1; end else $display("PASS the chip asks for more data (/INT)");
        if (nz < 500 || npos < 100 || nneg < 100) begin $display("FAIL: the chip does not talk"); errors = errors + 1; end else $display("PASS the chip talks: O_SPKR moves, both signs");
        if (st[7]) begin $display("FAIL: TS stays 1 after the stop frame"); errors = errors + 1; end else $display("PASS the stop frame ends the speech (TS = 0)");
        if (errors == 0) $display("ALL PASS"); else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
