// SPDX-License-Identifier: GPL-3.0-or-later
// The block provider of the EXL135 disk unit (T353 S10): the MiSTer protocol of fdc1772.v (sd_lba, sd_rd, sd_wr, sd_ack, sd_buff_addr, sd_dout, sd_dout_strobe, sd_din)
// served from the disk image in the DDR2 window instead of an SD card. The image is the file of the person: 655,360 bytes (80 tracks x 2 sides x 16 sectors x 256),
// written into the window by the app at DISK_LINE0 (0x0C0000 >> 4) and written back by the app when `writes` has changed.
//   img_mounted   one clock when `mounted` or `wp` changes (the controller reads img_size at that moment: 655,360 with an image, 0 without)
//   read          sd_rd: sd_ack goes up, the 32 lines of the 512-byte block come through the line port L and go out as 512 strobes of sd_dout, sd_ack goes down
//   write         sd_wr: sd_ack goes up, the 512 bytes are taken from sd_din by address, written as 32 lines; with `wp` or a block beyond the image nothing is written
// `writes` counts the blocks written to the window (wraps), `busy` is up while a block is on its way.
`timescale 1ns / 1ps
module exelvision_disk #(
    parameter [22:0] LINE0 = 23'hC000,
    parameter [31:0] BLOCKS = 32'd1280               // 655,360 / 512
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         mounted,
    input  wire         wp,
    output reg          img_mounted = 1'b0,
    output wire [31:0]  img_size,
    input  wire [31:0]  sd_lba,
    input  wire [1:0]   sd_rd,
    input  wire [1:0]   sd_wr,
    output reg          sd_ack = 1'b0,
    output reg  [8:0]   sd_buff_addr = 9'd0,
    output reg  [7:0]   sd_dout = 8'd0,
    output reg          sd_dout_strobe = 1'b0,
    input  wire [7:0]   sd_din,
    output reg  [15:0]  writes = 16'd0,
    output wire         busy,
    // the line port
    output reg          l_req = 1'b0,
    output reg          l_we = 1'b0,
    output reg  [22:0]  l_line = 23'd0,
    output reg  [127:0] l_d = 128'd0,
    input  wire [127:0] l_q,
    input  wire         l_ack
);
    assign img_size = mounted ? 32'd655360 : 32'd0;
    reg m_d = 1'b0, w_d = 1'b0;
    always @(posedge clk) begin
        m_d <= mounted; w_d <= wp;
        img_mounted <= (m_d != mounted) || (w_d != wp);
    end
    localparam [3:0] S_IDLE = 4'd0, S_RD_REQ = 4'd1, S_RD_WAIT = 4'd2, S_RD_OUT = 4'd3, S_WR_ADDR = 4'd4, S_WR_GET = 4'd5, S_WR_PUT = 4'd6, S_WR_WAIT = 4'd7, S_END = 4'd8, S_END2 = 4'd9;
    reg [3:0]   s = S_IDLE;
    reg [31:0]  lba = 32'd0;
    reg [5:0]   ln = 6'd0;                    // line of the block, 0 to 31
    reg [3:0]   k = 4'd0;                     // byte of the line
    reg [1:0]   w = 2'd0;                     // wait for the dual port's read
    reg [127:0] line = 128'd0;
    reg         ok = 1'b0;                    // the block is inside the image (and, for a write, the image is not protected)
    assign busy = (s != S_IDLE);
    wire [22:0] blk_line = LINE0 + {lba[17:0], 5'd0} + {17'd0, ln};
    always @(posedge clk) begin
        sd_dout_strobe <= 1'b0;
        if (rst) begin
            s <= S_IDLE; sd_ack <= 1'b0; l_req <= 1'b0;
        end else case (s)
        S_IDLE: begin
            ln <= 6'd0; k <= 4'd0;
            if (|sd_rd) begin lba <= sd_lba; ok <= (sd_lba < BLOCKS) && mounted; sd_ack <= 1'b1; s <= S_RD_REQ; end
            else if (|sd_wr) begin lba <= sd_lba; ok <= (sd_lba < BLOCKS) && mounted && !wp; sd_ack <= 1'b1; sd_buff_addr <= 9'd0; w <= 2'd2; s <= S_WR_ADDR; end
        end
        // ---- read: line by line from the window
        S_RD_REQ: begin
            if (ok) begin l_req <= 1'b1; l_we <= 1'b0; l_line <= blk_line; s <= S_RD_WAIT; end
            else begin line <= 128'd0; k <= 4'd0; s <= S_RD_OUT; end
        end
        S_RD_WAIT: if (l_ack) begin l_req <= 1'b0; line <= l_q; k <= 4'd0; s <= S_RD_OUT; end
        S_RD_OUT: begin
            sd_buff_addr <= {ln[4:0], k}; sd_dout <= line[8*k +: 8]; sd_dout_strobe <= 1'b1;
            k <= k + 4'd1;
            if (k == 4'd15) begin
                k <= 4'd0;
                if (ln == 6'd31) s <= S_END; else begin ln <= ln + 6'd1; s <= S_RD_REQ; end
            end
        end
        // ---- write: bytes by address out of the controller's buffer, a line at a time into the window
        S_WR_ADDR: begin                      // the address was set; the buffer's data follows two clocks later
            if (w != 2'd0) w <= w - 2'd1;
            else begin line[8*k +: 8] <= sd_din; s <= S_WR_GET; end
        end
        S_WR_GET: begin
            if (k == 4'd15) begin
                k <= 4'd0; s <= S_WR_PUT;
            end else begin
                k <= k + 4'd1; sd_buff_addr <= {ln[4:0], k + 4'd1}; w <= 2'd2; s <= S_WR_ADDR;
            end
        end
        S_WR_PUT: begin
            if (ok) begin l_req <= 1'b1; l_we <= 1'b1; l_line <= blk_line; l_d <= line; s <= S_WR_WAIT; end
            else s <= S_WR_WAIT;
        end
        S_WR_WAIT: if (!ok || l_ack) begin
            l_req <= 1'b0;
            if (ln == 6'd31) begin if (ok) writes <= writes + 16'd1; s <= S_END; end
            else begin ln <= ln + 6'd1; sd_buff_addr <= {ln[4:0] + 5'd1, 4'd0}; w <= 2'd2; s <= S_WR_ADDR; end
        end
        S_END: begin sd_ack <= 1'b0; s <= S_END2; end
        S_END2: s <= S_IDLE;
        default: s <= S_IDLE;
        endcase
    end
endmodule
