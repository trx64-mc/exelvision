// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/layer2_example.v). Owned by this core, yours to change; it is not part of the host contract.
//
// The Exelvision EXL100 core, made from the example core of core-example: a test picture as an RGB565 frame buffer in the DDR2, which the host's pixel layer shows on HDMI
// and the host's A/V port scans out at 15 kHz (host/hdmi_out.v, av_rgb.v).
// What is the host's contract here: the port list of this module (blocks/host-platform/large-core-host/contract/layer2_ports.txt),
// the register window cw_* at 0x101A0000, the e_* DDR2 port, the halt rule below, and the `[video]` rules of the frame buffer
// (core-example's docs/upstream/core-guide.md, "The frame buffer the host reads"). Everything else is the example's: the register block (rtl/exelvision_regs.v),
// the frame writer (rtl/exelvision_pixw.v), the raster and the picture (rtl/exelvision_dots.v, rtl/exelvision_video.v), the JTAG read of the window
// (rtl/exelvision_jrd.v), the clock loads, the idle values below.
// What this file fixes: a 352 x 200 picture, which stands in five places that change together: exelvision_pixw's COLS and LINES, exelvision_regs' PIX_W and
// GEOM_LINES, exelvision_video's W and H, app/desc.toml [video] w and h, and W and H of app/lib/exelvision.cc. ID "EXEL", four buffers.
// The large-core build (tools/build_core.sh) renames the module to `layer2`, the module the host top instantiates, and builds host and core flat as one bitstream
// (a large core). What the core does not use sits at the idle value of the host's decoupler: no drive, no IEC, no cartridge port, no sound.
// Network, USB and SD are the host's (the app uses them through the base); the way back to the host menu is the ICAP loader of the host top.
`timescale 1ns / 1ps
module layer2_exelvision (
    input  wire IEC_ATN_I,
    input  wire IEC_CLOCK_I,
    input  wire IEC_DATA_I,
    input  wire SLOT_DMAn,
    input  wire SLOT_EXROMn,
    input  wire SLOT_GAMEn,
    input  wire SLOT_IRQn,
    input  wire SLOT_NMIn,
    input  wire SLOT_RST_I,
    input  wire adc_bclk,
    input  wire adc_lrck,
    input  wire adc_sdo,
    input  wire ap_gnt,
    input  wire app_cart_force_tgl,
    input  wire app_cart_kill_tgl,
    input  wire app_pause,
    input  wire app_stop,
    input  wire audio_sample_en,
    input  wire c2n_motor_i,
    input  wire c2n_read_i,
    input  wire c2n_sense_i,
    input  wire c2n_write_i,
    input  wire c64_freeze,
    input  wire c64_gclk,
    input  wire c64_halt_req,
    input  wire c64_restore,
    input  wire c_rd_valid,
    input  wire c_rdy,
    input  wire c_wdf_rdy,
    input  wire core_reset_req,
    input  wire cpu_clk,
    input  wire cpu_rst,
    input  wire cw_re,
    input  wire cw_we,
    input  wire dbg_re,
    input  wire dbg_trx_sel,
    input  wire dbg_we,
    input  wire ddr_calib,
    input  wire dma_bus,
    input  wire dma_req_tgl,
    input  wire dma_rom,
    input  wire dma_we,
    input  wire drv_c64_rst_n,
    input  wire drv_c64_stop,
    input  wire drv_done_tgl,
    input  wire drv_io_rd,
    input  wire drv_io_wr,
    input  wire drv_t16,
    input  wire drv_t1k,
    input  wire drv_t4,
    input  wire e_rd_valid,
    input  wire e_rdy,
    input  wire gcr_io_rd,
    input  wire gcr_io_wr,
    input  wire iec_port_off,
    input  wire iec_rst_n_cpu,
    input  wire mclk,
    input  wire mclk_rst,
    input  wire port_req,
    input  wire port_rom,
    input  wire port_we,
    input  wire pp_grant,
    input  wire pp_ready,
    input  wire px_ev_flip,
    input  wire px_ev_vsync,
    input  wire reu_cmd_ready,
    input  wire reu_rdata_valid,
    input  wire sid2x_clk,
    input  wire sidcv_we,
    input  wire smp_en,
    input  wire smp_f_done_tgl,
    input  wire snp_rack,
    input  wire snp_req,
    input  wire snp_rwn,
    input  wire stop_tgl,
    input  wire sys_clk,
    input  wire sys_rst,
    input  wire turbo_upd,
    input  wire ui_clk,
    input  wire ui_rst,
    input  wire [11:0] sidcv_addr,
    input  wire [127:0] c_rd_data,
    input  wire [127:0] drv_done_rdata,
    input  wire [15:0] dma_addr,
    input  wire [15:0] port_addr,
    input  wire [15:0] reu_rdata,
    input  wire [15:0] sid_base,
    input  wire [15:0] sid_mask,
    input  wire [16:0] cw_addr,
    input  wire [1:0] drv_halt_s,
    input  wire [1:0] mc_halt_s,
    input  wire [1:0] sid_res,
    input  wire [1:0] sid_waves,
    input  wire [1:0] vmode_sys,
    input  wire [23:0] dbg_addr,
    input  wire [23:0] drv_io_addr,
    input  wire [23:0] gcr_io_addr,
    input  wire [25:0] snp_addr,
    input  wire [2:0] sid_split,
    input  wire [31:0] dbg_wdata,
    input  wire [31:0] host_caps,
    input  wire [31:0] sid_gains,
    input  wire [31:0] sid_gains2,
    input  wire [31:0] smp_f_data,
    input  wire [31:0] snp_rdata,
    input  wire [31:0] snp_wdata,
    input  wire [31:0] usr_access,
    input  wire [3:0] paddle_cmp_i,
    input  wire [3:0] reu_s2,
    input  wire [3:0] sid_digi,
    input  wire [3:0] snp_be,
    input  wire [4:0] c64_joy1,
    input  wire [4:0] c64_joy2,
    input  wire [4:0] machine_ctl,
    input  wire [4:0] sid_lv_addr,
    input  wire [5:0] app_s2,
    input  wire [63:0] c64_keys,
    input  wire [63:0] ddr_cal,
    input  wire [7:0] SLOT_DATA,
    input  wire [7:0] bus_m_s2,
    input  wire [7:0] cart_type_s2,
    input  wire [7:0] cw_wdata,
    input  wire [7:0] dma_wdata,
    input  wire [7:0] drv_io_wdata,
    input  wire [7:0] gcr_io_wdata,
    input  wire [7:0] port_wdata,
    input  wire [7:0] px_rdata,
    input  wire [7:0] sidcv_wdata,
    input  wire [7:0] snp_dack_tag,
    input  wire [7:0] snp_rack_tag,
    input  wire [7:0] snp_tag,
    input  wire [7:0] turbo_en,
    input  wire [7:0] turbo_prefer,
    input  wire [9:0] cram_addr,
    output wire IEC_ATN_O,
    output wire IEC_CLOCK_O,
    output wire IEC_DATA_O,
    output wire SLOT_ADDRDIR,
    output wire SLOT_ADDROEn,
    output wire SLOT_BA,
    output wire SLOT_DATADIR,
    output wire SLOT_DATAOEn,
    output wire SLOT_DOTCLK,
    output wire SLOT_IO1n,
    output wire SLOT_IO2n,
    output wire SLOT_PHI2,
    output wire SLOT_ROMHn,
    output wire SLOT_ROMLn,
    output wire ap_req,
    output wire c2n_motor_en,
    output wire c2n_motor_o,
    output wire c2n_read_en,
    output wire c2n_read_o,
    output wire c2n_sense_o,
    output wire c2n_write_en,
    output wire c2n_write_o,
    output wire c64_atn_o,
    output wire c64_ce,
    output wire c64_clk_o,
    output wire c64_data_o,
    output wire c64_halted,
    output wire c_en,
    output wire c_wdf_wren,
    output wire cart_active,
    output wire cw_ack,
    output wire cw_irq,
    output wire d7ff_ev,
    output wire dbg_ev,
    output wire dbg_own,
    output wire dbg_stop,
    output wire dma_done_tgl,
    output wire drv_clk_o,
    output wire drv_data_o,
    output wire drv_io_ack,
    output wire drv_io_nc,
    output wire drv_tgl,
    output wire drv_we,
    output wire e_en,
    output wire e_wdf_wren,
    output wire gate_frz,
    output wire gcr_io_ack,
    output wire gcr_io_nc,
    output wire paddle_adj_en,
    output wire paddle_adj_o,
    output wire paddle_dis_en,
    output wire paddle_dis_o,
    output wire pp_eof,
    output wire pp_req,
    output wire pp_valid,
    output wire px_re,
    output wire px_we,
    output wire reu_cmd_valid,
    output wire reu_cmd_we,
    output wire sid_sock1_n,
    output wire sid_sock2_n,
    output wire sid_sock_addr,
    output wire slot_ahi_t,
    output wire slot_d_t,
    output wire slot_rst_o,
    output wire slot_rw,
    output wire smp_f_tgl,
    output wire trx_j_rvalid,
    output wire win_cram_use,
    output wire win_port_rom,
    output wire win_port_use,
    output wire win_port_we,
    output wire [127:0] c_wdf_data,
    output wire [127:0] e_wdf_data,
    output wire [15:0] ap_addr,
    output wire [15:0] c_wdf_mask,
    output wire [15:0] e_wdf_mask,
    output wire [15:0] reu_wdata,
    output wire [15:0] slot_a,
    output wire [15:0] tx_view,
    output wire [15:0] win_port_addr,
    output wire [1:0] reu_wdata_we,
    output wire [23:0] reu_cmd_addr,
    output wire [255:0] drive_dbg,
    output wire [25:0] drv_addr,
    output wire [26:0] c_addr,
    output wire [26:0] e_addr,
    output wire [26:0] smp_f_addr,
    output wire [2:0] c_cmd,
    output wire [2:0] drive_leds_n,
    output wire [2:0] e_cmd,
    output wire [31:0] drv_wdata,
    output wire [31:0] trx_j_rdata,
    output wire [3:0] cram_rdata,
    output wire [3:0] drv_be,
    output wire [3:0] pix_color,
    output wire [4:0] c64_leds,
    output wire [7:0] ap_wdata,
    output wire [7:0] cw_rdata,
    output wire [7:0] d7ff_data,
    output wire [7:0] dma_rdata_q,
    output wire [7:0] drv_io_rdata,
    output wire [7:0] gcr_io_rdata,
    output wire [7:0] pp_data,
    output wire [7:0] ram_rdata,
    output wire [7:0] sid_lv_data,
    output wire [7:0] slot_d_o,
    output wire [7:0] win_port_wdata,
    output wire [8:0] pix_y,
    output wire [9:0] pix_x,
    output wire [9:0] win_cram_addr,
    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r
);

    // ---------------------------------------------------------------- the clock of the machine (T353 D3) and its reset
    // CTRL (0x0A0): b0 reset hold (the app's init hook sets it, its release hook clears it: Reset and Restart Core, app/lib/exelvision.cc), b1 halt.
    // The halt line is the host's rule: c64_halt_req carries the app's stop (host/top.v: c64_halt_req = machine_ctl[3] | (app_stop & app_pause)),
    // so never OR app_pause (a permission, 1 on the board the whole time) or app_stop into it: the machine would be held from power-on.
    // Every signal that crosses into clk is registered in its own clock first (no logic in front of a synchronizer) and then taken by two flops of its own;
    // the sources are OR-ed after the flops, never before.
    wire [7:0]  ctrl;
    wire        clk, pll_locked, rst_pll;
    exelvision_pll pll (.cpu_clk(cpu_clk), .cpu_rst(cpu_rst), .clk(clk), .locked(pll_locked), .rst(rst_pll));
    // sys_clk: the host's halt lines and the C64 keyboard and joysticks, one flop each (the host's app_input is combinational behind its own samples)
    reg         halt_h = 1'b0;
    reg  [63:0] keys_h = 64'd0;
    reg  [11:0] joy_h = 12'd0;
    always @(posedge sys_clk) begin
        halt_h <= c64_halt_req | mc_halt_s[1] | machine_ctl[1];
        keys_h <= c64_keys;
        joy_h  <= {c64_restore, 1'b0, c64_joy2, c64_joy1};
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] hold_s = 2'b11, halt_s = 2'b00, ctl1_s = 2'b00;
    always @(posedge clk) begin hold_s <= {hold_s[0], ctrl[0]}; halt_s <= {halt_s[0], halt_h}; ctl1_s <= {ctl1_s[0], ctrl[1]}; end
    wire        halt = halt_s[1] | ctl1_s[1];
    wire        m_rst = rst_pll | hold_s[1];

    // ---------------------------------------------------------------- the register block's words to the machine (cpu_clk -> clk) and the answer back
    wire         x_put, x_busy, x_done, cmd_v, rsp_m_v, rsp_v;
    wire [7:0]   x_cmd, cmd, rsp_m_d, rsp_d;
    wire [63:0]  x_data, cmd_d;
    exelvision_xfer #(.W(72)) xf_cmd (.a_clk(cpu_clk), .a_rst(cpu_rst), .a_put(x_put), .a_data({x_cmd, x_data}), .a_busy(x_busy), .a_done(x_done),
        .b_clk(clk), .b_valid(cmd_v), .b_data({cmd, cmd_d}));
    exelvision_xfer #(.W(8)) xf_rsp (.a_clk(clk), .a_rst(1'b0), .a_put(rsp_m_v), .a_data(rsp_m_d), .a_busy(), .a_done(),
        .b_clk(cpu_clk), .b_valid(rsp_v), .b_data(rsp_d));

    // ---------------------------------------------------------------- the machine
    wire [20:0]  rec_count;
    wire [15:0]  disk_writes;
    wire         rec_busy, rec_ovf, disk_busy;
    wire [7:0]   fb_latest, fb_seq;
    wire [15:0]  fb_over;
    wire        dotst, hblank, vblank, led_disco, k7_marcha, ddr_err, m_halted;
    wire [15:0] rgb565, memo_writes;
    wire [31:0] frames;
    wire signed [15:0] mix;
    exelvision_machine #(.BASE(32'h02000000)) machine (
        .clk(clk), .rst(m_rst), .halt(halt), .halted(m_halted),
        .cmd_v(cmd_v), .cmd(cmd), .cmd_d(cmd_d), .rsp_v(rsp_m_v), .rsp_d(rsp_m_d),
        .keys_in(keys_h), .joy_in(joy_h),
        .dotst(dotst), .rgb565(rgb565), .hblank(hblank), .vblank(vblank), .mix(mix),
        .frames(frames), .led_disco(led_disco), .k7_marcha(k7_marcha), .ddr_err(ddr_err), .memo_writes(memo_writes),
        .rec_count(rec_count), .rec_busy(rec_busy), .rec_ovf(rec_ovf), .disk_writes(disk_writes), .disk_busy(disk_busy),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid)
    );
    // the machine's state words to the register block (clk -> cpu_clk): one word in a handshake (exelvision_xfer, put whenever it is free), all of them
    // taken together, so no value is read half old and half new
    wire         st_v;
    wire [123:0] st_d;
    exelvision_xfer #(.W(124)) xf_st (.a_clk(clk), .a_rst(1'b0), .a_put(1'b1), .a_data({fb_latest, fb_seq, fb_over, frames, memo_writes, rec_count, rec_busy, rec_ovf, disk_writes, disk_busy, k7_marcha, led_disco, ddr_err, m_halted}),
        .a_busy(), .a_done(), .b_clk(cpu_clk), .b_valid(st_v), .b_data(st_d));
    wire [7:0]   s_latest = st_d[123:116], s_seq = st_d[115:108];
    wire [15:0]  s_over = st_d[107:92], s_memo = st_d[59:44];
    wire [31:0]  s_frames = st_d[91:60];
    wire [20:0]  s_rcount = st_d[43:23];
    wire         s_rbusy = st_d[22], s_rovf = st_d[21];
    wire [15:0]  s_dwrites = st_d[20:5];
    wire         s_dbusy = st_d[4];
    wire         s_k7 = st_d[3], s_led = st_d[2], s_derr = st_d[1], s_halted = st_d[0];
    // the host's view of Freeze and of the LED (sys_clk: two flops each, from a flop of clk)
    reg          led_q = 1'b0;
    always @(posedge clk) led_q <= led_disco;
    (* ASYNC_REG = "TRUE" *) reg [1:0] held_s = 2'b00, led_s = 2'b00;
    always @(posedge sys_clk) begin held_s <= {held_s[0], m_halted}; led_s <= {led_s[0], led_q}; end
    assign c64_halted = held_s[1];
    assign c64_leds = {4'd0, led_s[1]};
    // the status byte below is read by the app, now all in cpu_clk
    wire [7:0] status = {1'b0, s_k7, s_dbusy, 1'b0, s_derr, pll_locked, s_halted, ctrl[0] | ~pll_locked};

    // ---------------------------------------------------------------- the window the app reads (0x101A0000, app/gateware.toml)
    wire [31:0] fb_base, fb_stride;                 // cpu_clk: the register block's
    wire [31:0] fbu_base, fbu_stride;               // ui_clk: the frame writer's, in one handshake word
    exelvision_xfer #(.W(64)) xf_fb (.a_clk(cpu_clk), .a_rst(1'b0), .a_put(1'b1), .a_data({fb_base, fb_stride}), .a_busy(), .a_done(),
        .b_clk(ui_clk), .b_valid(), .b_data({fbu_base, fbu_stride}));
    // the register block's read port is shared with the JTAG read of the window (rtl/exelvision_jrd.v): it reads in clocks the app leaves free,
    // and the ack of its reads is not the app's
    wire        j_re, j_ack, regs_ack;
    wire [16:0] j_addr;
    exelvision_regs #(.ID(32'h4C455845), .GEOM_LINES(16'd288), .PIX_W(16'd384)) regs (     // ID "EXEL", byte 0 first
        .clk(cpu_clk), .we(cw_we), .re(cw_re | j_re), .addr(j_re ? j_addr : cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(regs_ack), .irq(cw_irq),
        .build(usr_access), .ddr_cal(ddr_cal), .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata),
        .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip), .ctrl(ctrl), .status(status), .info(s_frames), .memo_writes(s_memo), .rec_count(s_rcount), .rec_busy(s_rbusy), .rec_ovf(s_rovf), .disk_writes(s_dwrites),
        .fb_latest(s_latest), .fb_seq(s_seq), .fb_over(s_over), .fb_base(fb_base), .fb_stride(fb_stride),
        .x_put(x_put), .x_cmd(x_cmd), .x_data(x_data), .x_done(x_done), .rsp_v(rsp_v), .rsp_d(rsp_d)
    );
    assign cw_ack = regs_ack & ~j_ack;
    // trxdbg's `trx <off>` (MultiCore tools/trxdbg.sh): the window over JTAG, read only; out with the host's debug master (features without "jtag")
    exelvision_jrd jrd (
        .sys_clk(sys_clk), .dbg_addr(dbg_addr), .dbg_re(dbg_re), .dbg_we(dbg_we), .dbg_wdata(dbg_wdata), .dbg_trx_sel(dbg_trx_sel),
        .j_rdata(trx_j_rdata), .j_rvalid(trx_j_rvalid),
        .cpu_clk(cpu_clk), .cw_re(cw_re), .cw_we(cw_we), .j_re(j_re), .j_addr(j_addr), .rdata(cw_rdata), .j_ack(j_ack)
    );

    // the drive and GCR windows: nothing behind them, they answer at once with 0 (a stray access is no bus timeout)
    reg drv_ack_r = 1'b0, gcr_ack_r = 1'b0;
    always @(posedge cpu_clk) begin
        drv_ack_r <= drv_io_rd | drv_io_wr;
        gcr_ack_r <= gcr_io_rd | gcr_io_wr;
    end
    assign drv_io_ack = drv_ack_r;
    assign gcr_io_ack = gcr_ack_r;
    assign drv_io_rdata = 8'd0;
    assign gcr_io_rdata = 8'd0;
    assign drv_io_nc = 1'b0;
    assign gcr_io_nc = 1'b0;

    // ---------------------------------------------------------------- the picture: four RGB565 buffers in the DDR2 through the port e_*, 384 x 288 (T353 D9)
    // The TMS3556 draws 384 x 290 visible lines; the writer takes the first 288 (from the first border line), the last two border lines are dropped.
    exelvision_pixw #(.COLS(384), .LINES(288)) pixw (
        .sys_clk(clk), .sys_rst(m_rst), .dotst(dotst), .rgb565(rgb565), .hblank(hblank), .vblank(vblank),
        .quiet(), .frame_tgl(), .latest(fb_latest), .seq(fb_seq), .overruns(fb_over), .lines_out(), .e_acc(), .ui_dbg(),
        .fb_base(fbu_base), .fb_stride(fbu_stride),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy),
        .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren)
    );

    // ---------------------------------------------------------------- the raster signal on pix_color / pix_x / pix_y (host wiring, not the machine's)
    // Colour 0, never stops. It is not the machine's raster and not tied to the picture. The picture reaches HDMI only through the frame buffer
    // (exelvision_pixw.v -> DDR2 -> the host's pixel layer), at the HDMI rate of Picture; nothing on HDMI locks to this raster. What reads it: the A/V
    // port with its standard on Auto counts the lines per frame of pix_y (av_rgb.v, s60): 288 or more = 50 Hz, fewer = 60 Hz; and the pixel layer's still.
    // The machine is 50 Hz only (the TMS3556 module has no 525-line mode): 504 x 312 dots of 4 sys_clk = 2016 x 312 = 50.12 Hz, every System Mode.
    reg [1:0] dph = 2'd0;
    reg [9:0] dx = 10'd0;
    reg [8:0] dy = 9'd0;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx >= 10'd503) begin
                dx <= 10'd0;
                dy <= (dy >= 9'd311) ? 9'd0 : dy + 9'd1;
            end else dx <= dx + 10'd1;
        end
    end
    assign pix_color = 4'd0;
    assign pix_x = dx;
    assign pix_y = dy;

    // ---------------------------------------------------------------- sound: the machine's mix on the host's sample clock (T353 D10)
    // `mix` changes in clk (29 MHz); the host takes audio_l/audio_r on audio_sample_en (mclk). Into mclk one word at a time in a handshake, the last word held;
    // there it is filtered and reduced to the sample rate (exelvision_decim).
    wire        mx_v;
    wire [15:0] mx_d;
    exelvision_xfer #(.W(16)) xf_mix (.a_clk(clk), .a_rst(1'b0), .a_put(1'b1), .a_data(mix), .a_busy(), .a_done(), .b_clk(mclk), .b_valid(mx_v), .b_data(mx_d));
    reg signed [15:0] mx_q = 16'sd0;
    always @(posedge mclk) if (mx_v) mx_q <= mx_d;
    wire signed [15:0] snd;
    exelvision_decim decim (.mclk(mclk), .d(mx_q), .sample_en(audio_sample_en), .q(snd));
    assign audio_l = {snd, 8'd0};
    assign audio_r = {snd, 8'd0};

    // ---------------------------------------------------------------- a load on every clock port (MultiCore's DDT cores do the same)
    exelvision_clk_load ld_gclk (.clk(c64_gclk));
    exelvision_clk_load ld_sid2 (.clk(sid2x_clk));

    assign c64_ce = 1'b1;               // the enable of the host's c64_gclk gate: 0 would stop that clock
    assign gate_frz = 1'b1;             // the app's C64_STOP may pause the core (top.v: app_pause = gate_frz & !machine_ctl[4])

    // ---------------------------------------------------------------- idle values (the host decoupler's, MultiCore host/top.v)
    assign IEC_ATN_O = 1'b0;
    assign IEC_CLOCK_O = 1'b0;
    assign IEC_DATA_O = 1'b0;
    assign c64_atn_o = 1'b1;
    assign c64_clk_o = 1'b1;
    assign c64_data_o = 1'b1;
    assign drv_clk_o = 1'b1;
    assign drv_data_o = 1'b1;
    assign SLOT_ADDRDIR = 1'b1;
    assign SLOT_ADDROEn = 1'b1;
    assign SLOT_BA = 1'b1;
    assign SLOT_DATADIR = 1'b1;
    assign SLOT_DATAOEn = 1'b1;
    assign SLOT_DOTCLK = 1'b0;
    assign SLOT_IO1n = 1'b1;
    assign SLOT_IO2n = 1'b1;
    assign SLOT_PHI2 = 1'b0;
    assign SLOT_ROMHn = 1'b1;
    assign SLOT_ROMLn = 1'b1;
    assign slot_a = {16{1'b1}};
    assign slot_ahi_t = 1'b1;
    assign slot_d_o = {8{1'b1}};
    assign slot_d_t = 1'b1;
    assign slot_rst_o = 1'b0;
    assign slot_rw = 1'b1;
    assign ap_addr = 16'd0;
    assign ap_req = 1'b0;
    assign ap_wdata = 8'd0;
    assign cart_active = 1'b0;
    assign cram_rdata = 4'd0;
    assign d7ff_data = 8'd0;
    assign d7ff_ev = 1'b0;
    assign dbg_ev = 1'b0;
    assign dbg_own = 1'b0;
    assign dbg_stop = 1'b0;
    assign dma_done_tgl = 1'b0;
    assign dma_rdata_q = 8'd0;
    assign drive_dbg = 256'd0;
    assign drive_leds_n = {2'b11, ~s_dbusy};     // [0] floppy (T385): the disk controller is busy
    assign drv_addr = 26'd0;
    assign drv_be = 4'd0;
    assign drv_tgl = 1'b0;
    assign drv_we = 1'b0;
    assign drv_wdata = 32'd0;
    assign paddle_adj_en = 1'b0;
    assign paddle_adj_o = 1'b0;
    assign paddle_dis_en = 1'b0;
    assign paddle_dis_o = 1'b0;
    assign pp_data = 8'd0;
    assign pp_eof = 1'b0;
    assign pp_req = 1'b0;
    assign pp_valid = 1'b0;
    assign ram_rdata = 8'd0;
    assign reu_cmd_addr = 24'd0;
    assign reu_cmd_valid = 1'b0;
    assign reu_cmd_we = 1'b0;
    assign reu_wdata = 16'd0;
    assign reu_wdata_we = 2'd0;
    assign sid_lv_data = 8'd0;
    assign sid_sock1_n = 1'b1;
    assign sid_sock2_n = 1'b1;
    assign sid_sock_addr = 1'b0;
    assign smp_f_addr = 27'd0;
    assign smp_f_tgl = 1'b0;
    assign c2n_motor_en = 1'b0;
    assign c2n_motor_o = 1'b0;
    assign c2n_read_en = 1'b0;
    assign c2n_read_o = 1'b0;
    assign c2n_sense_o = 1'b0;
    assign c2n_write_en = 1'b0;
    assign c2n_write_o = 1'b0;
    assign tx_view = 16'd0;
    assign win_cram_addr = 10'd0;
    assign win_cram_use = 1'b0;
    assign win_port_addr = 16'd0;
    assign win_port_rom = 1'b0;
    assign win_port_use = 1'b0;
    assign win_port_wdata = 8'd0;
    assign win_port_we = 1'b0;

endmodule
