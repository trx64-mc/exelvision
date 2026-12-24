// SPDX-License-Identifier: GPL-3.0-or-later
// The tape recorder of the Exelvision core (T353 S9): what the 7020 writes on the cassette line (cas_out, the FSK of the ROM's write routine: MSB first, each bit
// four half periods, about 395 us for a 0 and 203 us for a 1) as a string of symbols in the DDR2, for the app to turn into a .k7 file (app/lib/k7dec.h).
// One symbol for each interval between two edges of the line: 00 long (a half period of a 0, 300 us or more), 01 short (a half period of a 1), 10 gap (no edge for
// 3 ms: the block is over; the next edge only starts the timer). 11 is padding in the last line. Symbol n of a line is bits [2n+1:2n]; 64 symbols make one 16-byte
// line, the lines go to the window from line REC_LINE0 on through the line port L of exelvision_ddr.v, 16384 lines (262,144 bytes, 1,048,576 symbols) at most.
// `start` (one clock) clears the recorder and arms it; `stop` (one clock) pads and writes the last line and disarms it. `count` is the number of symbols written
// to the line buffer (a gap counts), valid after `done`; `ovf` goes up when the window is full or a line could not be handed over in time (sticky until `start`).
`timescale 1ns / 1ps
module exelvision_rec #(
    parameter integer CLK_HZ = 29000000,
    parameter integer THR_US = 300,
    parameter integer GAP_MS = 3,
    parameter [22:0]  LINE0  = 23'h16000,            // 0x160000 >> 4
    parameter integer LINES  = 16384
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         cas,
    input  wire         start,
    input  wire         stop,
    output reg  [20:0]  count = 21'd0,
    output reg          armed = 1'b0,
    output reg          done = 1'b0,
    output wire         busy,                // armed, or the last line is still on its way
    output reg          ovf = 1'b0,
    // the line port
    output reg          l_req = 1'b0,
    output wire         l_we,
    output wire [22:0]  l_line,
    output wire [127:0] l_d,
    input  wire         l_ack
);
    localparam [31:0] T_THR = (CLK_HZ / 1000) * THR_US / 1000;
    localparam [31:0] T_GAP = (CLK_HZ / 1000) * GAP_MS;
    reg         cas_d = 1'b0, have = 1'b0;
    reg  [31:0] t = 32'd0;
    reg  [127:0] sh = 128'd0;                 // the symbols of the line being filled
    reg  [5:0]  n = 6'd0;                     // symbols in `sh`
    reg  [127:0] out = 128'd0;                // the line being written
    reg  [14:0] ln = 15'd0;                   // lines handed over so far
    reg         last = 1'b0;                  // the line in `out` is the last: `done` after its ack
    reg         flush = 1'b0;
    assign busy = armed | flush | l_req;
    assign l_we = 1'b1;
    assign l_line = LINE0 + {8'd0, ln};
    assign l_d = out;
    wire edge_c = (cas != cas_d);
    reg  [1:0] sym;
    reg        sym_v;
    always @* begin
        sym_v = 1'b0; sym = 2'b00;
        if (armed) begin
            if (edge_c) begin
                if (have) begin sym_v = 1'b1; sym = (t >= T_THR) ? 2'b00 : 2'b01; end
            end else if (have && t == T_GAP) begin sym_v = 1'b1; sym = 2'b10; end
        end
    end
    always @(posedge clk) begin
        cas_d <= cas;
        done <= 1'b0;
        if (rst) begin
            armed <= 1'b0; have <= 1'b0; l_req <= 1'b0; flush <= 1'b0; ovf <= 1'b0; count <= 21'd0; n <= 6'd0; ln <= 15'd0; t <= 32'd0;
        end else begin
            if (start) begin
                armed <= 1'b1; have <= 1'b0; ovf <= 1'b0; count <= 21'd0; n <= 6'd0; ln <= 15'd0; t <= 32'd0; l_req <= 1'b0; flush <= 1'b0; last <= 1'b0;
            end else begin
                if (armed) begin
                    if (edge_c) begin have <= 1'b1; t <= 32'd0; end
                    else if (have && t != T_GAP) t <= t + 32'd1;
                    if (sym_v && sym == 2'b10) have <= 1'b0;
                    if (sym_v) begin
                        sh[2*n +: 2] <= sym; n <= n + 6'd1; count <= count + 21'd1;
                        if (n == 6'd63) begin
                            if (l_req || ln >= LINES) ovf <= 1'b1;
                            else begin out <= {sym, sh[125:0]}; l_req <= 1'b1; end
                        end
                    end
                    if (stop) begin armed <= 1'b0; flush <= 1'b1; end
                end
                if (flush && !l_req && !(armed)) begin
                    flush <= 1'b0;
                    if (n != 6'd0 && ln < LINES) begin
                        out <= sh | ({128{1'b1}} << (2 * n)); l_req <= 1'b1; last <= 1'b1;
                    end else done <= 1'b1;
                end
                if (l_req && l_ack) begin
                    l_req <= 1'b0; ln <= ln + 15'd1;
                    if (last) begin last <= 1'b0; done <= 1'b1; end
                end
            end
        end
    end
endmodule
