// SPDX-License-Identifier: GPL-3.0-or-later
// exl_ir_tx alone (the virtual MC14497): every channel 0-61 is sent as the frame of the datasheet (AGC burst 540 us + 2840 us gap, start
// symbol, six bits LSB first in biphase, 540/590 us), decoded here by timing from the pin; after the key is let go, channel 62 follows.
// What the 7041's own firmware does with the frame is the real ROM's (S6 on the board).
`timescale 1ns / 1ps
module tb_ir;
    localparam integer CLK_HZ = 29000000;
    reg clk = 1'b0, reset_n = 1'b0;
    always #17.241 clk = ~clk;
    reg [5:0] canal = 6'd63;
    wire ir_n;
    exl_ir_tx #(.CLK_HZ(CLK_HZ)) dut (.clk(clk), .reset_n(reset_n), .us_pulso(16'd540), .us_gap(16'd590), .start_uno(1'b1), .canal(canal), .ir_n(ir_n));

    integer errors = 0, k, i;
    reg [5:0] got;
    real t0, tl;
    task frame(output [5:0] v, output real width_agc);
        real target;
        begin
            @(negedge ir_n);                       // the AGC burst starts
            t0 = $realtime;
            @(posedge ir_n); width_agc = ($realtime - t0) / 1000.0;
            // the start symbol falls at t0 + 3380 us; bit i begins at t0 + 3380 + 1130 * (i + 1) us: '1' = low first, '0' = high first,
            // so the pin is sampled 280 us into the bit
            for (i = 0; i < 6; i = i + 1) begin
                target = t0 + 1000.0 * (3380.0 + 1130.0 * (i + 1) + 280.0);
                #(target - $realtime);
                v[i] = ~ir_n;
            end
            target = t0 + 1000.0 * (3380.0 + 1130.0 * 7.0 + 50.0);     // past the last bit: the next falling edge is an AGC burst
            #(target - $realtime);
        end
    endtask
    real wagc;
    initial begin
        repeat (10) @(posedge clk);
        reset_n = 1'b1;
        for (k = 0; k < 62; k = k + 1) begin
            canal = k[5:0];
            frame(got, wagc);
            if (got !== k[5:0] || wagc < 530.0 || wagc > 550.0) begin errors = errors + 1; $display("FAIL channel %0d decoded %0d (AGC burst %0.1f us)", k, got, wagc); end
            canal = 6'd63;
            frame(got, wagc);                          // the repeat in flight or the release
            if (got === k[5:0]) frame(got, wagc);
            if (got !== 6'd62) begin errors = errors + 1; $display("FAIL channel %0d: release frame is %0d, not 62", k, got); end
            #70000000.0;          // let the emitter go idle (60 ms)
        end
        if (errors == 0) $display("ALL PASS: 62 channels sent, decoded and released");
        else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
