// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/rtl/example_regs.v), changed for the Exelvision core (T353). Owned by this core, yours to change; it is not
// part of the host contract.
//
// The register block: the bytes at 0x101A0000 in the app's window cw_*, the part of the host's TRX IO block (cores/common/trx_io.v) that the generic core
// application uses. The offsets are the ones of app/gateware.toml (TOML A); change both together. The block runs on cpu_clk. What the machine needs
// (ROM bytes, the configuration, keys, tape buttons, the Exelmemoire's second port) goes to the machine's clock as ONE word at a time through exelvision_xfer
// (x_put, x_cmd, x_data; the word is decoded in exelvision_machine.v): the ack of such an access is held until the machine has taken the word (x_done) and,
// for a read of the Exelmemoire, until its answer is here (rsp_v), or until TIMEOUT cpu_clk have gone by (the access is answered, STATUS b4 stays up; core
// guide, "wait with a time limit").
//   000-003 ID        the core's ID (parameter ID: four ASCII characters, byte 0 first)
//   004 CAPS 0xC0     b6 page 6 (pixel layer), b7 RGB565 pixel layer: the host's, forwarded below
//   005 CAPS2 0x02    b1 BUILD is there
//   006 CONTRACT      the layer-2 contract this core was written for (2)
//   008-00B BUILD     the bitstream's build stamp (USR_ACCESS)
//   010 IRQ_EN, 014 IRQ_CAUSE (W1C)   b7 page flip done (px_ev_flip), b6 video frame start (px_ev_vsync)
//   020-027 DDR_CAL   the host's DDR2 calibration
//   035-036 GEOM_LINES  lines of the frame buffer (16 bit)    037-038 PIX_W pixels per line of it (16 bit)
//   0A0 CTRL     RW   b0 reset hold (the app's init hook sets it, its release hook clears it), b1 halt (Freeze)
//   0A4 STATUS   RW   b0 in reset, b1 held (Freeze), b2 PLL locked, b3 DDR2 hub gave up, b4 a word to the machine timed out (sticky; a write clears it),
//                     b5 the EXL135 is busy, b6 the tape runs
//   0A8-0AB FRAMES R  frames the machine has drawn (32 bit)
//   0B0-0B7 CFG       RW  the configuration word (exelvision_machine.v): 0 Exeltel, 1 Exelmemoire, 2 EXL135, 3 mouse, 4 speech chip, 5 tape sound,
//                     6 orange joystick on port 2, 7 cartridge slot of the Exeltel, 9:8 modem speed, 10 carrier, 11 printer ready; 49:32 tape length
//   0B8 RAWKEY   RW   write: a key event of the USB keyboard, b7 release, b6:0 the HID usage (or 120 + the modifier bit); read: b0 = 1, room for 8 more
//                     events (every write waits until the machine has it)
//   0BA K7CTL    W    b0 play / pause, b1 rewind, b2 start the recorder, b3 stop it (one pulse each)
//   0C0 FB_LATEST R   b7 valid, b1:0 the buffer of the newest complete frame
//   0C1 FRAME_SEQ R   8 bit counter that changes with every complete frame
//   0C2-0C3 FB_OVERRUNS R   lines that could not be handed to the DDR2 side in time
//   0C4-0C7 FB_BASE   RW  DDR2 byte address of frame buffer 0 (default 0x01C00000: the REU block of the host)
//   0C8-0CB FB_STRIDE RW  bytes between the four frame buffers (default 0x00100000)
//   0D0 LD_SEL   RW   which memory LD_DATA loads: 0 ROM 7020, 1 ROM 7041, 2 cartridge, 3 CROS, 4 ROM 7040, 5 ROM 7042
//   0D2-0D3 LD_ADDR RW   16 bit address of the next LD_DATA byte
//   0D4 LD_DATA  W    the byte for LD_SEL at LD_ADDR; LD_ADDR then counts up
//   0E0-0E1 MEMO_ADDR RW  address in the Exelmemoire RAM (14 bit)
//   0E2 MEMO_DATA RW  write: the byte into the RAM at MEMO_ADDR; read: the byte of the RAM at MEMO_ADDR; MEMO_ADDR then counts up
//   0E8 REC_STATUS R   b0 the recorder runs or its last line is on its way, b1 the window was full
//   0EC-0EE REC_COUNT R   symbols recorded (21 bit)     0F0-0F1 DISK_WRITES R   blocks the EXL135 wrote to its image in the window (16 bit, wraps)
//   0F4 MOUSE_DX W, 0F5 MOUSE_DY W (sends the pair, then DX is 0), 0F6 MOUSE_BTN W (b1 right, b0 left; sends the buttons alone): the Exelmouse (T353 D15), signed 8 bit, up and right positive
//   0E4-0E5 MEMO_WRITES R  how often the 7020 wrote the Exelmemoire's RAM (16 bit, wraps): a change means the RAM must be saved
//   page 6 (0x6000-0x6FFF)   forwarded to the host's pixel layer (px_we, px_re, px_rdata)
//   everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module exelvision_regs #(
    parameter [31:0] ID = 32'h4C455845,         // "EXEL", byte 0 first
    parameter [15:0] GEOM_LINES = 16'd288,
    parameter [15:0] PIX_W = 16'd384,
    parameter integer TIMEOUT = 8192
) (
    input  wire        clk,                         // cpu_clk
    input  wire        we,
    input  wire        re,
    input  wire [16:0] addr,
    input  wire [7:0]  wdata,
    output wire [7:0]  rdata,
    output wire        ack,
    output wire        irq,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        ev_vsync,
    input  wire        ev_flip,
    output wire [7:0]  ctrl,
    input  wire [7:0]  status,                      // all of these are cpu_clk's (layer2 brings them over in one handshake word)
    input  wire [31:0] info,                        // FRAMES
    input  wire [15:0] memo_writes,
    input  wire [20:0] rec_count,
    input  wire        rec_busy,
    input  wire        rec_ovf,
    input  wire [15:0] disk_writes,
    input  wire [7:0]  fb_latest,
    input  wire [7:0]  fb_seq,
    input  wire [15:0] fb_over,
    output wire [31:0] fb_base,
    output wire [31:0] fb_stride,
    // the word to the machine and the answer
    output reg         x_put = 1'b0,
    output reg  [7:0]  x_cmd = 8'd0,
    output reg  [63:0] x_data = 64'd0,
    input  wire        x_done,
    input  wire        rsp_v,
    input  wire [7:0]  rsp_d
);
    // the offsets of app/gateware.toml (TOML A), copied here by hand: a register moved there moves here
    localparam [11:0] R_IDENT_ID = 12'h000;
    localparam [11:0] R_IDENT_CAPS = 12'h004;
    localparam [11:0] R_IDENT_CAPS2 = 12'h005;
    localparam [11:0] R_IDENT_CONTRACT = 12'h006;
    localparam [11:0] R_IDENT_BUILD = 12'h008;
    localparam [11:0] R_IRQ_IRQ_EN = 12'h010;
    localparam [11:0] R_IRQ_IRQ_CAUSE = 12'h014;
    localparam [11:0] R_DDR_CAL_DDR_CAL0 = 12'h020;
    localparam [11:0] R_DDR_CAL_DDR_CAL1 = 12'h024;
    localparam [11:0] R_GEOM_LINES = 12'h035;
    localparam [11:0] R_GEOM_PIX_W = 12'h037;
    localparam [11:0] R_MACHINE_CTRL = 12'h0A0;
    localparam [11:0] R_MACHINE_STATUS = 12'h0A4;
    localparam [11:0] R_MACHINE_FRAMES = 12'h0A8;
    localparam [11:0] R_CFG_CFG = 12'h0B0;
    localparam [11:0] R_KEYS_RAWKEY = 12'h0B8;
    localparam [11:0] R_KEYS_K7CTL = 12'h0BA;
    localparam [11:0] R_VIDEO_FB_LATEST = 12'h0C0;
    localparam [11:0] R_VIDEO_FRAME_SEQ = 12'h0C1;
    localparam [11:0] R_VIDEO_FB_OVERRUNS = 12'h0C2;
    localparam [11:0] R_VIDEO_FB_BASE = 12'h0C4;
    localparam [11:0] R_VIDEO_FB_STRIDE = 12'h0C8;
    localparam [11:0] R_LOAD_SEL = 12'h0D0;
    localparam [11:0] R_LOAD_ADDR = 12'h0D2;
    localparam [11:0] R_LOAD_DATA = 12'h0D4;
    localparam [11:0] R_MEMO_ADDR = 12'h0E0;
    localparam [11:0] R_MEMO_DATA = 12'h0E2;
    localparam [11:0] R_MEMO_WRITES = 12'h0E4;
    localparam [11:0] R_REC_STATUS = 12'h0E8;
    localparam [11:0] R_REC_COUNT = 12'h0EC;
    localparam [11:0] R_DISK_WRITES = 12'h0F0;
    localparam [11:0] R_MOUSE_DX = 12'h0F4;
    localparam [11:0] R_MOUSE_DY = 12'h0F5;
    localparam [11:0] R_MOUSE_BTN = 12'h0F6;
    reg [7:0]  ctrl_r = 8'h00;
    reg [31:0] fbb_r = 32'h01C00000, fbs_r = 32'h00100000;
    reg [63:0] cfg_r = 64'd0;
    reg [2:0]  ld_sel_r = 3'd0;
    reg [15:0] ld_addr_r = 16'd0;
    reg [13:0] memo_addr_r = 14'd0;
    reg [7:0]  mdx_r = 8'd0, mbtn_r = 8'd0;
    reg [7:0]  l_q = 8'd0, n_q = 8'd0, s_q = 8'd0;
    reg [15:0] o_q = 16'd0, w_q = 16'd0;
    reg [31:0] i_q = 32'd0;
    reg [20:0] rc_q = 21'd0;
    reg [7:0]  rs_q = 8'd0;
    reg [15:0] dw_q = 16'd0;
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [7:0]  q = 8'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0, timed_out = 1'b0;
    reg        pend = 1'b0, wait_rsp = 1'b0, put_next = 1'b0;
    reg [13:0] to = 14'd0;
    wire       win  = addr[16];
    wire [3:0] page = addr[15:12];
    wire [11:0] off = addr[11:0];
    wire [7:0] ev = {ev_flip, ev_vsync, 6'b000000};
    wire       reg_acc = !win && page == 4'h0;

    assign px_we = we & ~win & (page == 4'h6);
    assign px_re = re & ~win & (page == 4'h6);
    assign ctrl = ctrl_r;
    assign fb_base = fbb_r;
    assign fb_stride = fbs_r;
    assign ack = ack_r;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;

    // the access that waits for the machine: the word is built in the access clock, put one clock later
    wire wr_cfg  = we && reg_acc && off >= R_CFG_CFG && off < R_CFG_CFG + 12'd8;
    wire wr_key  = we && reg_acc && off == R_KEYS_RAWKEY;
    wire wr_k7   = we && reg_acc && off == R_KEYS_K7CTL;
    wire wr_ld   = we && reg_acc && off == R_LOAD_DATA;
    wire wr_memo = we && reg_acc && off == R_MEMO_DATA;
    wire rd_memo = re && reg_acc && off == R_MEMO_DATA;
    wire wr_ms   = we && reg_acc && (off == R_MOUSE_DY || off == R_MOUSE_BTN);
    wire stall   = wr_ms | wr_cfg | wr_key | wr_k7 | wr_ld | wr_memo | rd_memo;
    wire [2:0] cfg_idx = off[2:0] - R_CFG_CFG[2:0];
    reg [63:0] cfg_n;
    always @* begin
        cfg_n = cfg_r;
        cfg_n[8*cfg_idx +: 8] = wdata;
    end

    always @(posedge clk) begin
        l_q <= fb_latest; n_q <= fb_seq; o_q <= fb_over; w_q <= memo_writes; i_q <= info; s_q <= status; rc_q <= rec_count; rs_q <= {6'd0, rec_ovf, rec_busy}; dw_q <= disk_writes;
        cause <= cause | ev;
        ack_r <= 1'b0;
        x_put <= 1'b0;
        q_p6 <= 1'b0;
        if ((re | we) && !stall) ack_r <= 1'b1;
        if (re && !win && page == 4'h6) q_p6 <= 1'b1;

        // ---- the access that waits
        if (stall) begin
            pend <= 1'b1; to <= 14'd0; wait_rsp <= rd_memo; put_next <= 1'b1;
            x_data <= 64'd0;
            if (wr_cfg)  begin x_cmd <= 8'd2; x_data <= cfg_n; end
            if (wr_ms)   begin x_cmd <= 8'd6; x_data <= (off == R_MOUSE_DY) ? {44'd0, mbtn_r[1:0], wdata[7], wdata, mdx_r[7], mdx_r} : {44'd0, wdata[1:0], 18'd0}; end
            if (wr_key)  begin x_cmd <= 8'd3; x_data <= {56'd0, wdata}; end
            if (wr_k7)   begin x_cmd <= 8'd4; x_data <= {60'd0, wdata[3:0]}; end
            if (wr_ld)   begin x_cmd <= 8'd1; x_data <= {37'd0, ld_sel_r, ld_addr_r, wdata}; end
            if (wr_memo) begin x_cmd <= 8'd5; x_data <= {39'd0, 1'b1, 2'b00, memo_addr_r, wdata}; end
            if (rd_memo) begin x_cmd <= 8'd5; x_data <= {39'd0, 1'b0, 2'b00, memo_addr_r, 8'd0}; end
        end
        if (put_next) begin x_put <= 1'b1; put_next <= 1'b0; end
        if (pend) begin
            to <= to + 14'd1;
            if (x_done && !wait_rsp) begin ack_r <= 1'b1; pend <= 1'b0; end
            if (rsp_v && wait_rsp) begin q <= rsp_d; ack_r <= 1'b1; pend <= 1'b0; wait_rsp <= 1'b0; end
            if (to == TIMEOUT[13:0]) begin ack_r <= 1'b1; pend <= 1'b0; wait_rsp <= 1'b0; timed_out <= 1'b1; end
        end

        if (we && reg_acc) begin
            case (off)
                R_IRQ_IRQ_EN: irq_en <= wdata;
                R_IRQ_IRQ_CAUSE: cause <= (cause & ~wdata) | ev;
                R_MACHINE_CTRL: ctrl_r <= wdata;
                R_MACHINE_STATUS: timed_out <= 1'b0;
                R_VIDEO_FB_BASE: fbb_r[7:0] <= wdata;
                R_VIDEO_FB_BASE + 12'd1: fbb_r[15:8] <= wdata;
                R_VIDEO_FB_BASE + 12'd2: fbb_r[23:16] <= wdata;
                R_VIDEO_FB_BASE + 12'd3: fbb_r[31:24] <= wdata;
                R_VIDEO_FB_STRIDE: fbs_r[7:0] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd1: fbs_r[15:8] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd2: fbs_r[23:16] <= wdata;
                R_VIDEO_FB_STRIDE + 12'd3: fbs_r[31:24] <= wdata;
                R_LOAD_SEL: ld_sel_r <= wdata[2:0];
                R_LOAD_ADDR: ld_addr_r[7:0] <= wdata;
                R_LOAD_ADDR + 12'd1: ld_addr_r[15:8] <= wdata;
                R_LOAD_DATA: ld_addr_r <= ld_addr_r + 16'd1;
                R_MEMO_ADDR: memo_addr_r[7:0] <= wdata;
                R_MEMO_ADDR + 12'd1: memo_addr_r[13:8] <= wdata[5:0];
                R_MEMO_DATA: memo_addr_r <= memo_addr_r + 14'd1;
                R_MOUSE_DX: mdx_r <= wdata;
                R_MOUSE_DY: mdx_r <= 8'd0;
                R_MOUSE_BTN: mbtn_r <= wdata;
                default: ;
            endcase
            if (wr_cfg) cfg_r <= cfg_n;
        end
        if (rd_memo) memo_addr_r <= memo_addr_r + 14'd1;

        if (!(pend && wait_rsp) && !(rsp_v && wait_rsp)) q <= 8'h00;
        if (reg_acc && !rd_memo) begin
            case (off)
                R_IDENT_ID: q <= ID[7:0];
                R_IDENT_ID + 12'd1: q <= ID[15:8];
                R_IDENT_ID + 12'd2: q <= ID[23:16];
                R_IDENT_ID + 12'd3: q <= ID[31:24];
                R_IDENT_CAPS: q <= 8'hC0;
                R_IDENT_CAPS2: q <= 8'h02;
                R_IDENT_CONTRACT: q <= 8'd2;
                R_IDENT_BUILD: q <= build[7:0];
                R_IDENT_BUILD + 12'd1: q <= build[15:8];
                R_IDENT_BUILD + 12'd2: q <= build[23:16];
                R_IDENT_BUILD + 12'd3: q <= build[31:24];
                R_IRQ_IRQ_EN: q <= irq_en;
                R_IRQ_IRQ_CAUSE: q <= cause;
                R_DDR_CAL_DDR_CAL0: q <= ddr_cal[7:0];
                R_DDR_CAL_DDR_CAL0 + 12'd1: q <= ddr_cal[15:8];
                R_DDR_CAL_DDR_CAL0 + 12'd2: q <= ddr_cal[23:16];
                R_DDR_CAL_DDR_CAL0 + 12'd3: q <= ddr_cal[31:24];
                R_DDR_CAL_DDR_CAL1: q <= ddr_cal[39:32];
                R_DDR_CAL_DDR_CAL1 + 12'd1: q <= ddr_cal[47:40];
                R_DDR_CAL_DDR_CAL1 + 12'd2: q <= ddr_cal[55:48];
                R_DDR_CAL_DDR_CAL1 + 12'd3: q <= ddr_cal[63:56];
                R_GEOM_LINES: q <= GEOM_LINES[7:0];
                R_GEOM_LINES + 12'd1: q <= GEOM_LINES[15:8];
                R_GEOM_PIX_W: q <= PIX_W[7:0];
                R_GEOM_PIX_W + 12'd1: q <= PIX_W[15:8];
                R_MACHINE_CTRL: q <= ctrl_r;
                R_MACHINE_STATUS: q <= {s_q[7], s_q[6:5], timed_out, s_q[3:0]};
                R_MACHINE_FRAMES: q <= i_q[7:0];
                R_MACHINE_FRAMES + 12'd1: q <= i_q[15:8];
                R_MACHINE_FRAMES + 12'd2: q <= i_q[23:16];
                R_MACHINE_FRAMES + 12'd3: q <= i_q[31:24];
                R_CFG_CFG: q <= cfg_r[7:0];
                R_CFG_CFG + 12'd1: q <= cfg_r[15:8];
                R_CFG_CFG + 12'd2: q <= cfg_r[23:16];
                R_CFG_CFG + 12'd3: q <= cfg_r[31:24];
                R_CFG_CFG + 12'd4: q <= cfg_r[39:32];
                R_CFG_CFG + 12'd5: q <= cfg_r[47:40];
                R_CFG_CFG + 12'd6: q <= cfg_r[55:48];
                R_CFG_CFG + 12'd7: q <= cfg_r[63:56];
                R_KEYS_RAWKEY: q <= 8'h01;
                R_VIDEO_FB_LATEST: q <= l_q;
                R_VIDEO_FRAME_SEQ: q <= n_q;
                R_VIDEO_FB_OVERRUNS: q <= o_q[7:0];
                R_VIDEO_FB_OVERRUNS + 12'd1: q <= o_q[15:8];
                R_VIDEO_FB_BASE: q <= fbb_r[7:0];
                R_VIDEO_FB_BASE + 12'd1: q <= fbb_r[15:8];
                R_VIDEO_FB_BASE + 12'd2: q <= fbb_r[23:16];
                R_VIDEO_FB_BASE + 12'd3: q <= fbb_r[31:24];
                R_VIDEO_FB_STRIDE: q <= fbs_r[7:0];
                R_VIDEO_FB_STRIDE + 12'd1: q <= fbs_r[15:8];
                R_VIDEO_FB_STRIDE + 12'd2: q <= fbs_r[23:16];
                R_VIDEO_FB_STRIDE + 12'd3: q <= fbs_r[31:24];
                R_LOAD_SEL: q <= {5'b00000, ld_sel_r};
                R_LOAD_ADDR: q <= ld_addr_r[7:0];
                R_LOAD_ADDR + 12'd1: q <= ld_addr_r[15:8];
                R_MEMO_ADDR: q <= memo_addr_r[7:0];
                R_MEMO_ADDR + 12'd1: q <= {2'b00, memo_addr_r[13:8]};
                R_MEMO_WRITES: q <= w_q[7:0];
                R_MEMO_WRITES + 12'd1: q <= w_q[15:8];
                R_REC_STATUS: q <= rs_q;
                R_REC_COUNT: q <= rc_q[7:0];
                R_REC_COUNT + 12'd1: q <= rc_q[15:8];
                R_REC_COUNT + 12'd2: q <= {3'd0, rc_q[20:16]};
                R_DISK_WRITES: q <= dw_q[7:0];
                R_DISK_WRITES + 12'd1: q <= dw_q[15:8];
                default: ;
            endcase
        end
    end
endmodule
