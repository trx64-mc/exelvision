// SPDX-License-Identifier: GPL-3.0-or-later
// The DDR2 side of the machine's external memory (T353 D4, D7). Own file of this core. The protocol of the host's port c_* is that of
// blocks/reference-machines/msx/rtl/msx_ddr.v (one command at a time, ui_clk; a read answers with c_rd_valid; c_en drops for a clock between commands).
//
// Three readers on the machine's clock (clk, the 29 MHz of exelvision_pll), one engine:
//   A  mem_*     the 7020's cartridge, EXL135 RAM, Exelmemoire (when kept here), CROS, system ROM: byte reads and byte writes, the request is
//                held (mem_req) until the byte comes back as one clock of mem_ack with mem_q valid in it
//   B  k7_mem_*  the tape: one clock of k7_mem_rd, answered later by one clock of k7_mem_ack
//   C  vsm_mem_* the speech ROM: the same as B
//   L  l_*       whole 16-byte lines of the window, for the tape recorder (write) and the EXL135's disk image (read and write): the request is held (l_req) until
//                one clock of l_ack; a read has its line in l_q then. No cache: every request goes to the DDR2.
// Each reader has a one-line cache of 16 bytes (a sequential reader pays the DDR2 once in 16 bytes). A write goes to the DDR2 as a byte-masked
// write of one line and updates the line of A's cache when its tag matches; it never allocates.
// The address spaces, one window of the DDR2 that the app fills (byte address = BASE + offset):
//   0x000000-0x07FFFF  A: mem_addr of exl100.v (19 bits): cartridge 00000, EXL135 08000, Exelmemoire RAM 18000, CROS 1C000, system ROM 40000
//   0x080000-0x09FFFF  B: the tape, 128 KB
//   0x0A0000-0x0A3FFF  C: the speech ROM, 16 KB
//   0x0C0000-0x15FFFF  L: the EXL135's disk image, 655,360 bytes (80 tracks x 2 sides x 16 sectors x 256)
//   0x160000-0x19FFFF  L: the tape recorder's symbols, 256 KB
// The crossing: the request (line, data, mask, write) is set on clk and stays until the done toggle has come back, a toggle goes to ui_clk through
// two flops, the answer (128 bits) is held on ui_clk until the done toggle has crossed. A request that is not answered in TIMEOUT clk is given up:
// the reader gets FF, `err` goes high (sticky) and the engine is free again (core guide: wait with a time limit).
`timescale 1ns / 1ps
module exelvision_ddr #(
    parameter [31:0] BASE    = 32'h02000000,         // DDR2 byte address of the window (the app's ddr_write offset + 0x01000000)
    parameter integer TIMEOUT = 20000                // clk
) (
    input  wire         clk,
    input  wire         rst,
    // A: exl100 mem_*
    input  wire         mem_req,
    input  wire         mem_we,
    input  wire [18:0]  mem_addr,
    input  wire [7:0]   mem_din,
    output reg  [7:0]   mem_q,
    output reg          mem_ack,
    // B: tape
    input  wire         k7_rd,
    input  wire [16:0]  k7_addr,
    output reg  [7:0]   k7_q,
    output reg          k7_ack,
    // C: speech ROM
    input  wire         vsm_rd,
    input  wire [13:0]  vsm_addr,
    output reg  [7:0]   vsm_q,
    output reg          vsm_ack,
    output reg          err,
    // L: whole lines, the line number counted from the start of the window (byte offset >> 4)
    input  wire         l_req,
    input  wire         l_we,
    input  wire [22:0]  l_line,
    input  wire [127:0] l_d,
    output reg  [127:0] l_q,
    output reg          l_ack,
    // the host's port, ui_clk
    input  wire         ui_clk,
    input  wire         ui_rst,
    output reg  [26:0]  c_addr,
    output reg  [2:0]   c_cmd,
    output wire         c_en,
    input  wire         c_rdy,
    output reg  [127:0] c_wdf_data,
    output reg  [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire         c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid
);
    localparam [22:0] BASE_LINE = BASE[26:4];

    // ---------------------------------------------------------------- clk side
    // one cache line per reader, tagged with the line number inside the window (byte offset >> 4)
    reg [127:0] ca_d, cb_d, cc_d;
    reg [22:0]  ca_t, cb_t, cc_t;
    reg         ca_v = 1'b0, cb_v = 1'b0, cc_v = 1'b0;
    // B and C ask with a pulse: remember it and the address
    reg         b_pend = 1'b0, c_pend = 1'b0;
    reg [16:0]  b_a;
    reg [13:0]  c_a;
    wire [22:0] ln_a = {4'd0, mem_addr[18:4]};
    wire [22:0] ln_b = 23'h8000 + {10'd0, b_a[16:4]};       // 0x080000 >> 4
    wire [22:0] ln_c = 23'hA000 + {13'd0, c_a[13:4]};       // 0x0A0000 >> 4
    // the request to ui_clk: set before the toggle moves, unchanged until the done toggle has come back
    reg  [22:0]  rq_line = 23'd0;
    reg  [127:0] rq_data = 128'd0;
    reg  [15:0]  rq_mask = 16'hFFFF;                          // 1 = byte not written (c_wdf_mask polarity)
    reg          rq_we = 1'b0, rq_tgl = 1'b0;
    wire         dn_tgl;
    (* ASYNC_REG = "TRUE" *) reg [1:0] dn_s = 2'b00;
    reg          dn_q = 1'b0;
    wire [127:0] rd_line;                                     // held on ui_clk until the next command
    reg  [31:0]  to = 32'd0;
    localparam [2:0] S_IDLE = 3'd0, S_WAIT = 3'd1, S_LOST = 3'd2;
    reg  [2:0]   s = S_IDLE;
    reg  [1:0]   who = 2'd0;                                  // 0 A, 1 B, 2 C, 3 L
    reg  [3:0]   lane = 4'd0;
    reg          wr_r = 1'b0;
    wire         dn_new = (dn_s[1] != dn_q);
    reg          ack_ff = 1'b0;                               // answer FF (the engine gave up)

    task start(input [22:0] ln, input we, input [127:0] d, input [15:0] m);
        begin rq_line <= ln; rq_we <= we; rq_data <= d; rq_mask <= m; rq_tgl <= ~rq_tgl; to <= 32'd0; s <= S_WAIT; end
    endtask

    always @(posedge clk) begin
        mem_ack <= 1'b0; k7_ack <= 1'b0; vsm_ack <= 1'b0; l_ack <= 1'b0;
        dn_s <= {dn_s[0], dn_tgl};
        if (k7_rd) begin b_pend <= 1'b1; b_a <= k7_addr; end
        if (vsm_rd) begin c_pend <= 1'b1; c_a <= vsm_addr; end
        if (rst) begin
            s <= S_IDLE; ca_v <= 1'b0; cb_v <= 1'b0; cc_v <= 1'b0; b_pend <= 1'b0; c_pend <= 1'b0; err <= 1'b0;
            dn_q <= dn_s[1];
        end else case (s)
        S_IDLE: begin
            if (mem_req && !mem_ack) begin
                who <= 2'd0; lane <= mem_addr[3:0]; wr_r <= mem_we;
                if (mem_we) begin
                    if (ca_v && ca_t == ln_a) ca_d[8*mem_addr[3:0] +: 8] <= mem_din;
                    start(ln_a, 1'b1, {16{mem_din}}, ~(16'd1 << mem_addr[3:0]));
                end else if (ca_v && ca_t == ln_a) begin
                    mem_q <= ca_d[8*mem_addr[3:0] +: 8]; mem_ack <= 1'b1;
                end else start(ln_a, 1'b0, 128'd0, 16'hFFFF);
            end else if (b_pend) begin
                who <= 2'd1; lane <= b_a[3:0]; wr_r <= 1'b0;
                if (cb_v && cb_t == ln_b) begin k7_q <= cb_d[8*b_a[3:0] +: 8]; k7_ack <= 1'b1; b_pend <= 1'b0; end
                else start(ln_b, 1'b0, 128'd0, 16'hFFFF);
            end else if (c_pend) begin
                who <= 2'd2; lane <= c_a[3:0]; wr_r <= 1'b0;
                if (cc_v && cc_t == ln_c) begin vsm_q <= cc_d[8*c_a[3:0] +: 8]; vsm_ack <= 1'b1; c_pend <= 1'b0; end
                else start(ln_c, 1'b0, 128'd0, 16'hFFFF);
            end else if (l_req && !l_ack) begin
                who <= 2'd3; wr_r <= l_we;
                start(l_line, l_we, l_d, l_we ? 16'h0000 : 16'hFFFF);
            end
        end
        S_WAIT: begin
            to <= to + 32'd1;
            if (dn_new) begin
                dn_q <= dn_s[1]; s <= S_IDLE;
                case (who)
                2'd0: begin
                    if (!wr_r) begin ca_d <= rd_line; ca_t <= rq_line; ca_v <= 1'b1; mem_q <= rd_line[8*lane +: 8]; end
                    mem_ack <= 1'b1;
                end
                2'd1: begin cb_d <= rd_line; cb_t <= rq_line; cb_v <= 1'b1; k7_q <= rd_line[8*lane +: 8]; k7_ack <= 1'b1; b_pend <= 1'b0; end
                2'd2: begin cc_d <= rd_line; cc_t <= rq_line; cc_v <= 1'b1; vsm_q <= rd_line[8*lane +: 8]; vsm_ack <= 1'b1; c_pend <= 1'b0; end
                default: begin l_q <= rd_line; l_ack <= 1'b1; end
                endcase
            end else if (to == TIMEOUT) begin
                // the port does not answer: from now on every reader gets FF at once and `err` stays up until reset; a late answer is never taken
                err <= 1'b1; s <= S_LOST;
                case (who) 2'd0: begin mem_q <= 8'hFF; mem_ack <= 1'b1; end
                           2'd1: begin k7_q <= 8'hFF; k7_ack <= 1'b1; b_pend <= 1'b0; end
                           2'd2: begin vsm_q <= 8'hFF; vsm_ack <= 1'b1; c_pend <= 1'b0; end
                           default: begin l_q <= {16{8'hFF}}; l_ack <= 1'b1; end endcase
            end
        end
        S_LOST: begin
            if (mem_req && !mem_ack) begin mem_q <= 8'hFF; mem_ack <= 1'b1; end
            if (b_pend) begin k7_q <= 8'hFF; k7_ack <= 1'b1; b_pend <= 1'b0; end
            if (c_pend) begin vsm_q <= 8'hFF; vsm_ack <= 1'b1; c_pend <= 1'b0; end
            if (l_req && !l_ack) begin l_q <= {16{8'hFF}}; l_ack <= 1'b1; end
        end
        default: s <= S_IDLE;
        endcase
    end

    // ---------------------------------------------------------------- ui_clk side
    (* ASYNC_REG = "TRUE" *) reg [2:0] rq_s = 3'b000;
    reg         dn_u = 1'b0;
    reg  [127:0] line_u = 128'd0;
    assign dn_tgl  = dn_u;
    assign rd_line = line_u;
    localparam [1:0] U_IDLE = 2'd0, U_ISSUE = 2'd1, U_WAITR = 2'd2, U_GAP = 2'd3;
    reg  [1:0] u = U_IDLE;
    reg        c_en_r = 1'b0, c_wr_r = 1'b0;
    assign c_en       = c_en_r;
    assign c_wdf_wren = c_wr_r;
    wire taken = c_en_r && c_rdy && (!c_wr_r || c_wdf_rdy);
    always @(posedge ui_clk) begin
        rq_s <= {rq_s[1:0], rq_tgl};
        if (ui_rst) begin
            u <= U_IDLE; c_en_r <= 1'b0; c_wr_r <= 1'b0; c_cmd <= 3'd0; c_addr <= 27'd0; c_wdf_data <= 128'd0; c_wdf_mask <= 16'hFFFF;
        end else case (u)
        U_IDLE: if (rq_s[2] != rq_s[1]) begin
            // the request was set on clk a clock before its toggle moved, and does not change until dn_u moves
            c_addr     <= {1'b0, rq_line + BASE_LINE, 3'b000};
            c_cmd      <= rq_we ? 3'b000 : 3'b001;
            c_wdf_data <= rq_data;
            c_wdf_mask <= rq_mask;
            c_wr_r     <= rq_we;
            c_en_r     <= 1'b1;
            u          <= U_ISSUE;
        end
        U_ISSUE: if (taken) begin
            c_en_r <= 1'b0; c_wr_r <= 1'b0;
            if (c_cmd == 3'b000) begin dn_u <= ~dn_u; u <= U_GAP; end
            else u <= U_WAITR;
        end
        U_WAITR: if (c_rd_valid) begin line_u <= c_rd_data; dn_u <= ~dn_u; u <= U_GAP; end
        U_GAP: u <= U_IDLE;
        default: u <= U_IDLE;
        endcase
    end
endmodule
