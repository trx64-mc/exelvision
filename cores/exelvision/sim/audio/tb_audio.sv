// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of the sound (rtl/exelvision_audio.v, T353 D10, #376): the level, the limit, and what the 48 kHz rate cannot carry. Stimuli of our own, no ROM.
`timescale 1ns / 1ps
module tb_audio;
    reg clk = 1'b0; always #17.241 clk = ~clk;                    // the machine's 29 MHz
    reg mclk = 1'b0; always #40.688 mclk = ~mclk;                 // the host's 12.288 MHz
    reg signed [13:0] voz = 14'sd0; reg cas = 1'b0, tape_on = 1'b0, tape = 1'b0;
    wire signed [15:0] mix, q;
    exelvision_mix mixer (.clk(clk), .voz(voz), .cas(cas), .tape_on(tape_on), .tape(tape), .mix(mix));
    reg signed [15:0] mx = 16'sd0; reg [7:0] c = 8'd0; reg en = 1'b0;
    always @(posedge mclk) begin c <= c + 8'd1; en <= c == 8'd127; mx <= mix; end
    exelvision_decim decim (.mclk(mclk), .d(mx), .sample_en(en), .q(q));

    real hz = 0.0;                                               // the cassette line's square wave; 0: it holds
    initial forever begin if (hz == 0.0) #1000; else begin #(0.5e9 / hz) cas = ~cas; end end

    integer errors = 0, lo, hi;
    task measure(input integer n);                               // the lowest and highest of n samples, after 100 to settle (the square wave finishes the half period it is in)
        integer i;
        begin
            repeat (100) @(negedge en);
            lo = 100000; hi = -100000;
            for (i = 0; i < n; i = i + 1) begin @(negedge en); if (q < lo) lo = q; if (q > hi) hi = q; end
        end
    endtask
    task check(input ok, input string what);
        begin
            if (ok) $display("PASS %s (samples %0d .. %0d)", what, lo, hi); else begin $display("FAIL %s (samples %0d .. %0d)", what, lo, hi); errors = errors + 1; end
        end
    endtask
    initial begin
        #100000;
        cas = 1'b1; measure(50); check(lo == 10240 && hi == 10240, "the cassette line held high is 10240 (0.1.1: 6144)");
        cas = 1'b0; measure(50); check(lo == -10240 && hi == -10240, "held low it is -10240");
        voz = 14'sd820; measure(50); check(lo == -2040 && hi == -2040, "speech is ten times the chip's value: 820 on the low line is -2040 (0.1.1: two times)");
        voz = 14'sd8191; cas = 1'b1; tape_on = 1'b1; tape = 1'b1; measure(50); check(lo == 32758 && hi == 32758, "speech, line and tape at their highest: 32758, the chip's limit holds");
        voz = -14'sd8192; cas = 1'b0; tape = 1'b0; measure(50); check(lo == -32768 && hi == -32768, "at their lowest: -32768, no wrap");
        voz = 14'sd0; tape_on = 1'b0;
        hz = 1000.0; measure(200); check(hi >= 10000 && lo <= -10000, "a tone of 1 kHz passes at its level");
        // 44 kHz is above half the sample rate: taken as it is it comes out at 4 kHz with the full 10240
        hz = 44000.0; measure(200); check(hi < 540 && lo > -540, "a tone of 44 kHz does not come out as one of 4 kHz (more than 25 dB down)");
        if (errors == 0) $display("ALL PASS"); else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
