// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/sim/l2/tb_l2.cpp), changed for the Exelvision core (T353). Owned by this core.
// The host's side (clocks, halt line, register window, DDR2, the frame-buffer rules) is the example's; the picture, the registers and the checks are this core's:
// the machine runs the own test programs of sim/machine/mkrom.py (no third-party ROM), loaded through the register window (LD_SEL, LD_ADDR, LD_DATA) while
// the machine is held, and the picture they draw is compared with the one made from their VRAM pattern, row by row in the DDR2 as the host's layer reads it.
//
// The layer2 bench of the example core (l2.sh): the core's board top, layer2_example.v, as it is, with the host's side as host/top.v
// gives it on the board. A bench of the machine under a top of its own never saw layer2: a halt line that holds the machine from power-on, a frame
// writer whose rows are not the host's rows, both pass such a bench and show black or noise on the board. This one sees them.
//
// What stands in for the host:
//   - the clocks cpu_clk 100 MHz, ui_clk 75 MHz, sys_clk 31.5 MHz, mclk 12.288 MHz; the core's own clock, if it makes one, from unisim.v;
//   - the lines top.v computes from the core's own outputs, again before every evaluation: app_pause = gate_frz & !machine_ctl[4]
//     (host/top.v:1289), c64_halt_req = machine_ctl[3] | (app_stop & app_pause) (top.v:1293); app_stop = app_s2[1] & !dbg_own
//     (top.v:1292) is the app's C64_STOP (Freeze), driven by this bench; machine_ctl = 0 as after power-on (top.v:412, only JTAG writes it);
//   - the register window cw_*: one access at a time, request for one cpu_clk, data with cw_ack, through the host's two register stages: one on
//     the request (top.v:533-549, cw_*_r) and one on the ack and the data (top.v:1609-1619, cw_ack_q, cw_rdata_q);
//   - the debug master (jtag_dbg.v) and the host's selection of the core's debug window (top.v dbg_trx_sel, dbg_is_trx): trxdbg's `trx <off>`;
//   - the DDR2 behind mig_arb: c_* reads come back 22..52 ui_clk later in order, writes take their byte mask; e_* is busy one clock in eight;
//   - the app: it writes the descriptor's fb_base and fb_stride to the registers as the app's video init does (MultiCore coreapp/src/video.cc), after
//     checking that the registers' reset values are the same, then polls FRAME_SEQ and FB_LATEST as its flip does.
//
//   tb_l2 [--frames N]
//
// Checks: the machine runs (STATUS b1 "held" 0), N frames counted (machine.frames), a frame published (video.fb_latest b7, video.frame_seq moves,
// e_* writes); the frames lie where the host's layer reads them: buffer b at FB_BASE + b * FB_STRIDE, rows of w * 2 bytes back to back (the
// host's PX_STRIDE = [video] w x bytes per pixel, rows 16-byte aligned), so no e_* write lands outside w * h * 2 bytes of a buffer and the
// newest buffer is written whole, and the example's picture (colour bars) is where the host's rows put it; the test picture follows PICTURE (the
// menu's reg_bind register); the raster on pix_x / pix_y is 504 x 312 and 501 x 263 with VMODE b0 (the 60 Hz the A/V port counts); the init hook's
// hold (CTRL b0) holds the machine (STATUS b0 1, frames stand) and the release hook's clear lets it run; JTAG reads the window as the app does, alone
// and while the app reads it; then Freeze: the app's stop (app_stop) holds the machine (STATUS b1 1, frames stand still) and its release lets it run on.
// Exit: 0 pass, 1 fail, 2 error.
#include "l2top.h"        // l2.sh: the Verilated top (VTOP), FB_W and FB_H of app/desc.toml [video]
#include "verilated.h"
#include "regs.h"          // l2.sh: R_<BLOCK>_<PROPERTY>, the register offsets of the core's app/gateware.toml
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <unordered_map>
#include <vector>
#include <string>

static VTOP *t;

// ---------------------------------------------------------------- the DDR2: 64 KiB pages on demand, byte addresses
struct Ddr {
    std::unordered_map<uint32_t, std::vector<uint8_t>> pages;
    uint8_t &at(uint32_t a)
    {
        auto &p = pages[a >> 16];
        if (p.empty()) p.assign(65536, 0);
        return p[a & 0xFFFF];
    }
} ddr;

// ---------------------------------------------------------------- the host's side
static uint8_t machine_ctl = 0;     // top.v:412, power-on value
static bool app_stop = false;       // top.v:1292: app_s2[1] & !dbg_own, the app's C64_STOP (Freeze)

static void host_lines()
{
    const bool app_pause = t->gate_frz && !(machine_ctl >> 4 & 1);                     // top.v:1289
    t->app_pause = app_pause;
    t->app_stop = app_stop;
    t->machine_ctl = machine_ctl;
    t->c64_halt_req = (machine_ctl >> 3 & 1) | (app_stop && app_pause);                // top.v:1293
}
static void eval()
{
    host_lines();
    t->eval();
    host_lines();       // gate_frz is the core's output: once more with its new value
    t->eval();
}

// the DDR2 model, run before every rising edge of ui_clk
struct Rd { uint32_t byte; uint64_t due; };
static std::deque<Rd> rq;
static uint64_t ui_cycle = 0, e_writes = 0, c_reads = 0, c_writes = 0, tape_reads = 0, tape_first = 0, tape_outside = 0;
static bool tape_watch = false;               // --tape: count the hub's reads of the tape window (machine window 0x02000000, tape at +0x80000)
// the frame buffers as the host's layer reads them; fb_stride 0 until the bench has read the registers
static uint32_t fb_base = 0, fb_stride = 0;
static uint64_t e_outside = 0;                       // e_* writes outside the w * h * 2 bytes of every buffer
static std::vector<uint8_t> fb_seen[4];              // per buffer: the 16-byte words of its w * h * 2 bytes written
static uint32_t lcg = 1;
static void ddr_pre_edge()
{
    t->c_rd_valid = 0;
    if (!rq.empty() && rq.front().due <= ui_cycle) {
        for (int i = 0; i < 4; i++) {
            uint32_t w = 0;
            for (int j = 0; j < 4; j++) w |= (uint32_t)ddr.at(rq.front().byte + i * 4 + j) << (8 * j);
            t->c_rd_data[i] = w;
        }
        t->c_rd_valid = 1;
        rq.pop_front();
    }
    t->c_rdy = 1;                   // mig_arb: c_rdy = ok && c_en, the cartridge port first (host/ddr2_port.v)
    t->c_wdf_rdy = 1;
    lcg = lcg * 1103515245u + 12345u;
    t->e_rdy = ((lcg >> 16) % 8) != 0;
    if (t->e_en && t->e_rdy && t->e_cmd == 0) {
        const uint32_t a = t->e_addr * 2u;           // e_addr counts 16-bit units
        for (int j = 0; j < 16; j++)
            if (!(t->e_wdf_mask >> j & 1)) ddr.at(a + j) = (t->e_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
        e_writes++;
        if (fb_stride) {
            const uint32_t off = a - fb_base, b = off / fb_stride, in = off % fb_stride;
            if (a >= fb_base && b < 4 && in < FB_W * FB_H * 2u) fb_seen[b][in / 16] = 1; else e_outside++;
        }
    }
    if (t->c_en && t->c_rdy) {
        const uint32_t a = t->c_addr * 2u;
        if (t->c_cmd == 1) {
            rq.push_back({ a, ui_cycle + 22 + (lcg >> 8) % 31 });
            c_reads++;
            if (tape_watch && a >= 0x02080000u && a < 0x020A0000u) { if (!tape_reads) tape_first = a; tape_reads++; }
            else if (tape_watch && a >= 0x02080000u - 0x80000u && a < 0x02080000u) tape_outside++;
        } else {
            for (int j = 0; j < 16; j++)
                if (!(t->c_wdf_mask >> j & 1)) ddr.at(a + j) = (t->c_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
            c_writes++;
        }
    }
}

// the register window, run before every rising edge of cpu_clk: the app's master asks for one clock and waits from the next clock for the ack,
// which brings the data; top.v puts one register stage on the request (top.v:533-549, cw_*_r) and one on the ack and the data (top.v:1609-1619,
// cw_ack_q, cw_rdata_q), so the core sees the request a clock late and the master its ack a clock late. A core whose ack or data hold for one
// clock only where the master looks passes a bench without the stages and fails on the board; this one sees it.
enum { B_IDLE, B_ISSUE, B_WAIT, B_DONE };
static int bus = B_IDLE, bus_we = 0, bus_wait = 0;
static uint32_t bus_addr = 0;
static uint8_t bus_wdata = 0, bus_rdata = 0;
static bool rq_re = false, rq_we = false;           // the request register's input: the master's request this clock
static uint32_t rq_addr = 0;
static uint8_t rq_wdata = 0;
static bool ack_q = false;                          // cw_ack_q, cw_rdata_q
static uint8_t rdata_q = 0;
static void cpu_pre_edge()
{
    if (bus == B_WAIT) {
        if (ack_q) { bus_rdata = rdata_q; bus = B_DONE; }
        else if (++bus_wait > 64) { fprintf(stderr, "tb_l2: no cw_ack for 0x%03X\n", bus_addr); exit(2); }
    }
    ack_q = t->cw_ack; rdata_q = t->cw_rdata;
    t->cw_we = rq_we; t->cw_re = rq_re; t->cw_addr = rq_addr; t->cw_wdata = rq_wdata;
    rq_we = rq_re = false;
    if (bus == B_ISSUE) {
        rq_we = bus_we; rq_re = !bus_we; rq_addr = bus_addr; rq_wdata = bus_wdata;
        bus = B_WAIT; bus_wait = 0;
    }
}

// the debug master (host/jtag_dbg.v and the selection in top.v: dbg_trx_sel = the addresses 0x101000-0x101FFF, dbg_is_trx registered at
// the edge of re or we), run before every rising edge of sys_clk: re or we for one clock; the master takes the read data at the first edge, from
// the edge of `re` on, at which the host's registered selection and the core's trx_j_rvalid are both high
enum { J_IDLE, J_ISSUE, J_WAIT, J_DONE };
static int jt = J_IDLE;
static bool jt_we = false, jt_pending = false, jt_is_trx = false;
static uint32_t jt_addr = 0, jt_wdata = 0, jt_rdata = 0;
static void sys_pre_edge()
{
    t->dbg_re = 0; t->dbg_we = 0;
    if (jt == J_ISSUE) {
        t->dbg_addr = jt_addr; t->dbg_wdata = jt_wdata; t->dbg_re = !jt_we; t->dbg_we = jt_we;
        jt_pending = !jt_we;
        jt = jt_we ? J_DONE : J_WAIT;
    }
    t->dbg_trx_sel = (t->dbg_addr >> 12) == 0x101;
    eval();
    if (jt_pending && jt_is_trx && t->trx_j_rvalid) { jt_rdata = t->trx_j_rdata; jt_pending = false; jt = J_DONE; }
    if (t->dbg_re || t->dbg_we) jt_is_trx = t->dbg_trx_sel;
}

// the raster on pix_x / pix_y (layer2's host wiring), sampled at every rising edge of sys_clk while `ras_on`: the largest values seen
static bool ras_on = false;
static uint32_t ras_x = 0, ras_y = 0;

// ---------------------------------------------------------------- time: picoseconds, the next edge of each clock
static uint64_t now = 0;
static const uint64_t H_CPU = 5000, H_UI = 6667, H_SYS = 15859, H_MCLK = 40687;
static uint64_t n_cpu = H_CPU, n_ui = H_UI, n_sys = H_SYS, n_mclk = H_MCLK;
static void step()
{
    uint64_t tn = n_cpu;
    if (n_ui < tn) tn = n_ui;
    if (n_sys < tn) tn = n_sys;
    if (n_mclk < tn) tn = n_mclk;
    if (n_ui == tn && !t->ui_clk) ddr_pre_edge();
    if (n_cpu == tn && !t->cpu_clk) cpu_pre_edge();
    if (n_sys == tn && !t->sys_clk) sys_pre_edge();
    if (n_cpu == tn) { t->cpu_clk = !t->cpu_clk; n_cpu += H_CPU; }
    if (n_ui == tn) { t->ui_clk = !t->ui_clk; n_ui += H_UI; if (t->ui_clk) ui_cycle++; }
    const bool sys_rise = n_sys == tn && !t->sys_clk;
    if (n_sys == tn) { t->sys_clk = !t->sys_clk; n_sys += H_SYS; }
    if (n_mclk == tn) { t->mclk = !t->mclk; n_mclk += H_MCLK; }
    now = tn;
    eval();
    if (sys_rise && ras_on) {
        if (t->pix_x > ras_x) ras_x = t->pix_x;
        if (t->pix_y > ras_y) ras_y = t->pix_y;
    }
}
static void run_us(uint64_t us) { const uint64_t end = now + us * 1000000ull; while (now < end) step(); }

static uint8_t access(uint32_t addr, bool we, uint8_t v)
{
    bus = B_ISSUE; bus_we = we; bus_addr = addr; bus_wdata = v;
    while (bus != B_DONE) step();
    bus = B_IDLE;
    return bus_rdata;
}
static uint8_t rd8(uint32_t a) { return access(a, false, 0); }
static void wr8(uint32_t a, uint8_t v) { access(a, true, v); }
static uint32_t rd32(uint32_t a) { uint32_t v = 0; for (int i = 3; i >= 0; i--) v = v << 8 | rd8(a + i); return v; }
static void wr32(uint32_t a, uint32_t v) { for (int i = 0; i < 4; i++) wr8(a + i, (uint8_t)(v >> (8 * i))); }
// trxdbg's `trx <off>` (MultiCore tools/trxdbg.py _trx_page): the page to 0x101400, then the word at 0x101000 + (off & 0xFFF) / 4
static void jt_start(uint32_t addr, bool we, uint32_t v) { jt = J_ISSUE; jt_addr = addr; jt_we = we; jt_wdata = v; }
static uint32_t jt_wait()
{
    for (uint64_t end = now + 100000000ull; jt != J_DONE; step())
        if (now > end) { fprintf(stderr, "tb_l2: the JTAG read of 0x%06X got no trx_j_rvalid\n", jt_addr); exit(2); }
    jt = J_IDLE;
    return jt_rdata;
}
static uint32_t jt_read(uint32_t off)
{
    jt_start(0x101400, true, off >> 12 & 0xF); jt_wait();
    jt_start(0x101000 + ((off & 0xFFF) >> 2), false, 0);
    return jt_wait();
}
// the largest pix_x and pix_y over `ms` milliseconds, after one frame to settle
static void raster(uint32_t &x, uint32_t &y, uint64_t ms)
{
    run_us(21000);
    ras_x = ras_y = 0; ras_on = true;
    run_us(ms * 1000);
    ras_on = false;
    x = ras_x; y = ras_y;
}

static int fails = 0;
static void check(bool ok, const char *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) fails++;
}

// a pixel of buffer b, row y, column x, as the host's layer reads it: PX_STRIDE = w x 2 bytes from row to row
static uint16_t host_pixel(uint32_t b, uint32_t y, uint32_t x)
{
    const uint32_t a = fb_base + b * fb_stride + y * (FB_W * 2u) + x * 2u;
    return (uint16_t)(ddr.at(a) | ddr.at(a + 1) << 8);
}

// the hex files of sim/machine/mkrom.py (one byte a line); L2_ROMDIR names the folder
static std::vector<uint8_t> read_hex(const char *name, size_t n)
{
    std::vector<uint8_t> v;
    std::string path = std::string(getenv("L2_ROMDIR") ? getenv("L2_ROMDIR") : ".") + "/" + name;
    FILE *f = fopen(path.c_str(), "r");
    if (!f) { fprintf(stderr, "tb_l2: cannot open %s\n", path.c_str()); exit(2); }
    unsigned x;
    while (v.size() < n && fscanf(f, "%x", &x) == 1) v.push_back((uint8_t)x);
    fclose(f);
    if (v.size() != n) { fprintf(stderr, "tb_l2: %s holds %zu bytes, expected %zu\n", path.c_str(), v.size(), n); exit(2); }
    return v;
}
// the register-window loader of the app (app/lib/exelvision.cc load_rom): LD_SEL, LD_ADDR, then LD_DATA bytes, the address counts up
static void load(uint8_t sel, const std::vector<uint8_t> &d)
{
    wr8(R_LOAD_SEL, sel);
    wr8(R_LOAD_ADDR, 0); wr8(R_LOAD_ADDR + 1, 0);
    for (uint8_t b : d) wr8(R_LOAD_DATA, b);
}
// the picture of the own test program: 250 lines of 122 bytes in the VRAM (120 counter bytes, two zeros), three plane bytes for each 8 pixels, shown
// from x 32 and line 18 of the 384 x 290 frame; the writer keeps the first 288 lines
static uint16_t reference(uint32_t x, uint32_t y)
{
    if (x < 32 || x >= 352 || y < 18 || y >= 268) return 0;
    const uint32_t c = (x - 32) >> 3, a = (y - 18) * 122 + 3 * c, bit = 7 - ((x - 32) & 7);
    auto vram = [](uint32_t i) -> uint8_t { return (i % 122) < 120 ? (uint8_t)((i / 122 * 120 + i % 122) & 0xFF) : 0; };
    const bool b = vram(a) >> bit & 1, g = vram(a + 1) >> bit & 1, r = vram(a + 2) >> bit & 1;
    return (uint16_t)((r ? 0xF800 : 0) | (g ? 0x07E0 : 0) | (b ? 0x001F : 0));
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    int frames_wanted = 3;
    for (int i = 1; i < argc; i++)
        if (!strcmp(argv[i], "--frames") && i + 1 < argc) frames_wanted = atoi(argv[++i]);
    bool tape = false;
    for (int i = 1; i < argc; i++)
        if (!strcmp(argv[i], "--tape")) tape = true;

    t = new VTOP;
    // power-on: every reset of the host for 2 us, ddr_calib high (the DDR2 calibrated)
    t->cpu_rst = 1; t->ui_rst = 1; t->sys_rst = 1; t->mclk_rst = 1; t->ddr_calib = 1;
    eval();
    run_us(2);
    t->cpu_rst = 0; t->ui_rst = 0; t->sys_rst = 0; t->mclk_rst = 0;
    run_us(20);
    const uint32_t id = rd32(R_IDENT_ID);
    printf("ident 0x%08X\n", id);
    check(id == 0x4C455845u, "the ID is \"EXEL\"");
    check((FB_W * 2u) % 16 == 0, "the host's row stride (w x 2 bytes of app/desc.toml [video]) is a multiple of 16 (pix_layer.v PX_STRIDE)");
    check(rd8(R_GEOM_PIX_W) + (rd8(R_GEOM_PIX_W + 1) << 8) == FB_W && rd8(R_GEOM_LINES) + (rd8(R_GEOM_LINES + 1) << 8) == FB_H,
          "the registers geom.pix_w and geom.lines are the descriptor's w and h");

    // the app's video init (MultiCore coreapp/src/video.cc:300-305): the descriptor's fb_base and fb_stride are written to the registers; the registers'
    // reset values in the RTL must be the same numbers
    const uint32_t reset_base = rd32(R_VIDEO_FB_BASE), reset_stride = rd32(R_VIDEO_FB_STRIDE);
    printf("reset FB_BASE 0x%08X FB_STRIDE 0x%08X; descriptor 0x%08X 0x%08X\n", reset_base, reset_stride, DESC_FB_BASE, DESC_FB_STRIDE);
    check(reset_base == DESC_FB_BASE && reset_stride == DESC_FB_STRIDE, "the registers' reset values are the descriptor's fb_base and fb_stride (RTL and TOML agree)");
    fb_base = DESC_FB_BASE;
    fb_stride = DESC_FB_STRIDE;
    wr32(R_VIDEO_FB_BASE, fb_base);
    wr32(R_VIDEO_FB_STRIDE, fb_stride);
    for (auto &s : fb_seen) s.assign(FB_W * FB_H * 2 / 16, 0);
    const uint8_t seq0 = rd8(R_VIDEO_FRAME_SEQ);

    // the core's own clock: the PLL is locked (STATUS b2), the machine's reset follows
    run_us(30);
    check(rd8(R_MACHINE_STATUS) & 4, "the PLL is locked (STATUS b2)");
    if (!(rd8(R_MACHINE_STATUS) & 4)) { printf("FAIL\nthe core's clock does not run: nothing else can be checked\n"); return 1; }

    // init's hold (CTRL b0), then the ROMs through the window: 7020 (2 KB), 7041 (4 KB), the cartridge (32256 bytes), as the app does it
    wr8(R_MACHINE_CTRL, 1);
    run_us(5);
    check(rd8(R_MACHINE_STATUS) & 1, "init's hold (CTRL b0): STATUS b0 = 1");
    const std::vector<uint8_t> r20 = read_hex("rom20.hex", 2048), r41 = read_hex("rom41.hex", 4096), cart = read_hex("cart.hex", 32256);
    load(0, r20); load(1, r41); load(2, cart);
    check(!(rd8(R_MACHINE_STATUS) & 0x10), "46 KB through LD_DATA: every access was answered by the machine (no timeout, STATUS b4 = 0)");
    wr8(R_MACHINE_CTRL, 0);
    run_us(200);
    check(!(rd8(R_MACHINE_STATUS) & 3), "release: the machine runs (STATUS b0 = 0, b1 held = 0)");

    // the own test program fills the VRAM (0.46 s of machine time); frames count meanwhile
    const uint32_t f0 = rd32(R_MACHINE_FRAMES);
    for (int ms = 0; ms < 620; ms++) run_us(1000);
    const uint32_t f = rd32(R_MACHINE_FRAMES);
    printf("frames %u, e_ writes %llu, c_ reads %llu, c_ writes %llu\n", f - f0, (unsigned long long)e_writes,
           (unsigned long long)c_reads, (unsigned long long)c_writes);
    check(f - f0 >= 28 && f - f0 <= 34, "the machine counts frames at 50 Hz (machine.frames: 28 to 34 in 0.62 s)");
    run_us(25000);      // the last frame's lines are on their way to the DDR2 after the count
    const uint8_t latest = rd8(R_VIDEO_FB_LATEST);
    check((latest & 0x80) && e_writes > 0, "a frame is published to the frame buffers (video.fb_latest b7, e_ writes)");
    check(rd8(R_VIDEO_FRAME_SEQ) != seq0, "video.frame_seq moved (the app's flip sees a new frame)");
    size_t whole = 0;
    for (uint8_t s : fb_seen[latest & 3]) whole += s;
    printf("frame buffers at 0x%08X, 0x%X apart; buffer %u: %zu of %zu words of %u x %u written; %llu e_ writes outside\n", fb_base,
           fb_stride, latest & 3, whole, fb_seen[0].size(), FB_W, FB_H, (unsigned long long)e_outside);
    check(e_outside == 0 && whole == fb_seen[0].size(), "the frames lie where the host's layer reads them (rows of w * 2 bytes)");

    // the picture of the machine, read with the host's stride, against the reference made from the program's VRAM pattern
    uint32_t mism = 0, lit = 0;
    for (uint32_t y = 0; y < FB_H; y++)
        for (uint32_t x = 0; x < FB_W; x++) {
            const uint16_t p = host_pixel(latest & 3, y, x), e = reference(x, y);
            mism += p != e;
            lit += e != 0;
        }
    printf("picture: %u x %u pixels, %u differ from the reference (%u non-black in the reference)\n", FB_W, FB_H, mism, lit);
    check(lit > 20000 && mism == 0, "the picture the machine draws is in the frame buffer, row by row, as the host's layer reads it (384 x 288)");

    // the raster the A/V port counts (av_rgb.v s60: fewer than 288 lines = 60 Hz): 504 x 312 dots of 4 sys_clk, 50 Hz in every System Mode
    uint32_t rx = 0, ry = 0;
    raster(rx, ry, 45);
    printf("raster: %u x %u dots of 4 sys_clk (%.2f Hz)\n", rx + 1, ry + 1, 1e12 / ((rx + 1) * (ry + 1) * 4.0 * 2 * H_SYS));
    check(rx == 503 && ry == 311, "the raster is 504 x 312 (50 Hz)");

    // the hold again: the machine stops, no frame
    wr8(R_MACHINE_CTRL, 1);
    run_us(20);
    const uint32_t fh = rd32(R_MACHINE_FRAMES);
    run_us(50000);
    check((rd8(R_MACHINE_STATUS) & 1) && rd32(R_MACHINE_FRAMES) == fh, "init's hold (CTRL b0): the machine is in reset (STATUS b0 = 1), no frame");
    wr8(R_MACHINE_CTRL, 0);
    run_us(50000);
    check(!(rd8(R_MACHINE_STATUS) & 1) && rd32(R_MACHINE_FRAMES) != fh, "release (CTRL b0 = 0): the machine runs again");

    // the window over JTAG (rtl/exelvision_jrd.v): the words the app reads, one after the other, and while the app reads the window itself
    const uint32_t j_id = jt_read(R_IDENT_ID), j_fb = jt_read(R_VIDEO_FB_BASE);
    printf("JTAG: ident 0x%08X, fb_base 0x%08X\n", j_id, j_fb);
    check(j_id == id && j_fb == fb_base, "JTAG reads the window as the app does (trxdbg trx: ident, video.fb_base)");
    bool app_ok = true;
    uint32_t j_par = 0;
    int rounds = 0;
    for (int k = 0; k < 8; k++) {
        jt_start(0x101000 + ((R_IDENT_ID & 0xFFF) >> 2), false, 0);
        for (int i = 0; jt != J_DONE && i < 64; i++, rounds++) app_ok &= rd32(R_VIDEO_FB_BASE) == fb_base;
        j_par = jt_wait();
        if (j_par != id) break;
    }
    printf("JTAG beside the app: %d app reads of video.fb_base, last JTAG word 0x%08X\n", rounds, j_par);
    check(app_ok && j_par == id && rounds > 8, "JTAG and the app read the window at the same time, each its own word");

    // Freeze: the app's stop holds the machine, its release lets it run on
    app_stop = true;
    run_us(20);
    check(rd8(R_MACHINE_STATUS) & 2, "Freeze: the app's stop holds the machine (STATUS b1 = 1)");
    const uint32_t fz = rd32(R_MACHINE_FRAMES);
    run_us(50000);
    check(rd32(R_MACHINE_FRAMES) == fz, "Freeze: no frame while held");
    app_stop = false;
    run_us(50000);
    check(!(rd8(R_MACHINE_STATUS) & 2) && rd32(R_MACHINE_FRAMES) != fz, "Freeze released: the machine runs on");

    // the tape through the register window (S8, --tape): a .k7 in the tape window of the DDR2 as the app's ddr_write puts it, its length in cfg.tape_len, the deck rewound and
    // started through keys.k7ctl. The player waits 0.5 s (its start-up silence), then reads the file from its first byte through the hub: the first line it asks for is the
    // window's first line, and it reads nothing outside the window. STATUS b6 says the tape runs; rewind stops it.
    if (tape) {
        const uint32_t TAPE_N = 3000;
        for (uint32_t i = 0; i < TAPE_N; i++) ddr.at(0x02080000u + i) = (uint8_t)(i * 5 + 1);
        for (int k = 0; k < 4; k++) wr8(R_CFG_TAPE_LEN + k, (uint8_t)(TAPE_N >> (8 * k)));
        wr8(R_KEYS_K7CTL, 2);
        run_us(20);
        check(!(rd8(R_MACHINE_STATUS) & 0x40), "tape: rewound, the deck does not run (STATUS b6 = 0)");
        tape_watch = true; tape_reads = 0; tape_outside = 0;
        wr8(R_KEYS_K7CTL, 1);
        run_us(20);
        check(rd8(R_MACHINE_STATUS) & 0x40, "tape: play through keys.k7ctl: the deck runs (STATUS b6 = 1)");
        for (int ms = 0; ms < 560; ms++) run_us(1000);
        printf("tape reads %llu, first line at 0x%08llX, outside %llu\n", (unsigned long long)tape_reads, (unsigned long long)tape_first, (unsigned long long)tape_outside);
        check(tape_reads > 0 && tape_first == 0x02080000u, "tape: the first read of the player is the first line of the tape window");
        check(tape_outside == 0 && (rd8(R_MACHINE_STATUS) & 0x40), "tape: nothing is read below the window, the deck still runs");
        wr8(R_KEYS_K7CTL, 2);
        run_us(20);
        check(!(rd8(R_MACHINE_STATUS) & 0x40), "tape: rewind stops the deck");
        tape_watch = false;
    }

    // the register window answers every access whatever the machine does: with the machine's clock gone (the PLL not locked) an access that waits
    // for the machine is answered after its time limit and STATUS b4 says so; checked by the control "pll" of l2.sh, not here
    check(!(rd8(R_MACHINE_STATUS) & 0x10), "no access of this run timed out (STATUS b4 = 0)");

    printf("%s\n", fails ? "FAIL" : "PASS");
    t->final();
    delete t;
    return fails ? 1 : 0;
}
