// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/app/tests/test_example.cc), changed for the Exelvision core (T353). Owned by this core, yours to change; it is not part of the host contract.
//
// The host test of the Exelvision core's library (lib/exelvision.cc), built with the host's C++ compiler against the pinned SDK's include/ and the driver
// table of app/gateware.toml (the SDK's tools/descrec.py drivers). `bash tools/test.sh` builds and runs it with the host C++ compiler against the SDK restored by `trx64mc-cli restore`
// (`--require-sdk` fails without the SDK). A fake LibApi stands in for the base: the core's register window as an array with the loader of the machine behind it, the DDR2 window,
// the board's System Mode. No ROM of a third party is here: the check of the two CPU ROMs is shown with test patterns whose SHA-1 the test sets through exelvision_rom_expect.
//   L1  the library registers: its operations, its state, the export corehooks at major 1 reaching the member start
//   L2  init sets CTRL b0 (the hold) and release clears it, the other bits of CTRL stay: Reset and Restart Core hold and release the machine
//   L3  start asks the host for the 50 Hz row (the machine has no other) and never writes C64_VIDEOFORMAT (io->video_format)
//   L4  the ROM of the 7020 and the 7041: wrong size, wrong content (refused with the expected SHA-1, nothing loaded), the right one (loaded byte for byte through load.sel,
//       load.addr, load.data); the expected SHA-1 of the two dumps are those of the spec (D8)
//   L5  the CROS goes through the loader, the EXL135 boot ROM into the DDR2 window at 0x12000 of the machine's window
//   L6  a timeout of the machine (STATUS b4) is reported to the person
//   L7  a base of another major is refused
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include "libapi.h"
#include "libfmt.h"
#include "core_hooks.h"
#include "drvtab.h"

extern "C" int exelvision_register(const LibApi *api, LibRecord *out);
extern "C" void exelvision_rom_expect(int which, const char *sha1_hex);

static int fails;
#define CHECK(c) do { const bool ok_ = (c); printf("%s line %d: %s\n", ok_ ? "ok  " : "FAIL", __LINE__, #c); fails += !ok_; } while (0)

static uint32_t off(uint32_t addr) { return addr - DRV_ident_ADDR; }

// ---- the base, as far as the library uses it
static uint8_t regs[0x10000];                // the core's window, offsets from 0x101A0000
static int video_format_calls = 0, board_sys = -1;
static uint8_t ld_mem[8][65536];             // the machine's loader: what arrived at which select and address
static uint32_t ld_n[8];
static uint8_t ld_sel = 0;
static uint16_t ld_addr = 0;
static bool ld_timeout = false;
static uint32_t ddr_off = 0, ddr_len = 0;
static uint8_t ddr_buf[8192];
static uint8_t io_rd(uint32_t r)
{
    if (r == off(DRV_machine_status_ADDR)) {
        return ld_timeout ? 0x10 : 0;
    }
    return r < sizeof regs ? regs[r] : 0;
}
static void io_wr(uint32_t r, uint8_t v)
{
    if (r == off(DRV_load_sel_ADDR)) { ld_sel = v & 7; }
    else if (r == off(DRV_load_addr_ADDR)) { ld_addr = (uint16_t)((ld_addr & 0xFF00) | v); }
    else if (r == off(DRV_load_addr_ADDR) + 1) { ld_addr = (uint16_t)((ld_addr & 0x00FF) | (v << 8)); }
    else if (r == off(DRV_load_data_ADDR)) { ld_mem[ld_sel][ld_addr++] = v; ld_n[ld_sel]++; }
    else if (r < sizeof regs) { regs[r] = v; }
}
static void io_ddr_write(uint32_t o, const void *p, uint32_t n) { ddr_off = o; ddr_len = n; memcpy(ddr_buf, p, n < sizeof ddr_buf ? n : sizeof ddr_buf); }
static void io_video_format(uint8_t) { video_format_calls++; }
static void board_video_set_system(int sys) { board_sys = sys; }

static LibRecord rec;

static int call(const char *name, const uint8_t *data, uint32_t n, char *msg, int msglen)
{
    OpArgs a;
    OpOut o;
    memset(&a, 0, sizeof a);
    memset(&o, 0, sizeof o);
    a.n = 1;
    a.pv[0] = data;
    a.nv[0] = n;
    o.msg = msg;
    o.msglen = msglen;
    for (int i = 0; i < rec.nops; i++) {
        if (strcmp(rec.ops[i].name, name) == 0) {
            return rec.ops[i].fn(0, a, o);
        }
    }
    return -1000;
}
static void pattern(uint8_t *p, int n, int k) { for (int i = 0; i < n; i++) { p[i] = (uint8_t)(i * 7 + 3 + k); } }
static void reset_loader() { memset(ld_n, 0, sizeof ld_n); ld_timeout = false; }

int main()
{
    SvcIo io;
    SvcBoard board;
    LibApi api;
    memset(&io, 0, sizeof io);
    memset(&board, 0, sizeof board);
    memset(&api, 0, sizeof api);
    memset(&rec, 0, sizeof rec);
    io.size = sizeof io;
    io.rd = io_rd;
    io.wr = io_wr;
    io.ddr_write = io_ddr_write;
    io.video_format = io_video_format;
    board.size = sizeof board;
    board.video_set_system = board_video_set_system;
    api.struct_size = sizeof api;
    api.abi_major = U2A_ABI_MAJOR;
    api.abi_minor = U2A_BASE_MINOR;
    api.io = &io;
    api.board = &board;

    // L1
    CHECK(exelvision_register(&api, &rec) == 0);
    const char *want[] = { "exelvision.save", "exelvision.put_7020", "exelvision.put_7041", "exelvision.put_cros", "exelvision.put_exeldisk" };
    int found = 0;
    for (int i = 0; i < rec.nops; i++) {
        for (const char *w : want) {
            found += strcmp(rec.ops[i].name, w) == 0;
        }
    }
    CHECK(rec.nops == 5 && found == 5);
    CHECK(rec.nstates == 1 && strcmp(rec.states[0].name, "exelvision.frames") == 0);
    CHECK(rec.nexport_list == 1 && strcmp(rec.export_list[0].name, "corehooks") == 0 && rec.export_list[0].major == 1);
    const CoreHooks *h = (const CoreHooks *)rec.export_list[0].table;
    CHECK(h && h->size == rec.export_list[0].size && h->size == offsetof(CoreHooks, menu_closed));
    CHECK(h && h->init && h->release && h->start && !h->warm_reset && !h->cold_start);
    if (!h || !h->init || !h->release || !h->start) {
        printf("test_exelvision: FAILED\n");
        return 1;
    }

    // L2
    char msg[240] = "";
    const uint32_t ctrl = off(DRV_machine_ctrl_ADDR);
    regs[ctrl] = 0x02;
    CHECK(h->init(msg, sizeof msg) == 0 && regs[ctrl] == 0x03);
    CHECK(h->release(msg, sizeof msg) == 0 && regs[ctrl] == 0x02);

    // L3
    CHECK(h->start(msg, sizeof msg) == 0 && board_sys == 0 && video_format_calls == 0);

    // L4
    static uint8_t buf[4096], bad[4096];
    pattern(buf, 2048, 0);
    msg[0] = 0;
    CHECK(call("exelvision.put_7020", buf, 2047, msg, sizeof msg) == OPE_FAILED && strstr(msg, "2048 bytes"));
    CHECK(ld_n[0] == 0);
    // not the dump: refused with the SHA-1 the machine expects (spec D8), nothing loaded
    msg[0] = 0;
    CHECK(call("exelvision.put_7020", buf, 2048, msg, sizeof msg) == OPE_FAILED && strstr(msg, "98a07297dcdacef41c793c197b6496dac1e8e744") && strstr(msg, "not the dump"));
    CHECK(ld_n[0] == 0);
    pattern(bad, 4096, 0);
    msg[0] = 0;
    CHECK(call("exelvision.put_7041", bad, 4096, msg, sizeof msg) == OPE_FAILED && strstr(msg, "b71d545664a974d8ad39bdf600c5b9884c3efab6"));
    CHECK(ld_n[1] == 0);
    // with the test patterns as the dumps
    const char *sha20 = "5a324345d8bbcf8c242c3774ef46ea31dc0b666f", *sha41 = "6272f6754cd52a09ecc9c22764b6cc138a7c907b";
    exelvision_rom_expect(0, sha20);
    exelvision_rom_expect(1, sha41);
    reset_loader();
    CHECK(call("exelvision.put_7020", buf, 2048, msg, sizeof msg) == OPE_OK && ld_n[0] == 2048 && memcmp(ld_mem[0], buf, 2048) == 0);
    pattern(buf, 4096, 0);
    CHECK(call("exelvision.put_7041", buf, 4096, msg, sizeof msg) == OPE_OK && ld_n[1] == 4096 && memcmp(ld_mem[1], buf, 4096) == 0);
    buf[100] ^= 1;
    msg[0] = 0;
    CHECK(call("exelvision.put_7041", buf, 4096, msg, sizeof msg) == OPE_FAILED && strstr(msg, "not the dump"));

    // L5
    static uint8_t cros[8192];
    pattern(cros, 8192, 5);
    reset_loader();
    CHECK(call("exelvision.put_cros", cros, 8192, msg, sizeof msg) == OPE_OK && ld_n[3] == 8192 && memcmp(ld_mem[3], cros, 8192) == 0);
    CHECK(call("exelvision.put_cros", cros, 8000, msg, sizeof msg) == OPE_FAILED);
    CHECK(call("exelvision.put_exeldisk", cros, 8192, msg, sizeof msg) == OPE_OK && ddr_off == 0x01012000 && ddr_len == 8192 && memcmp(ddr_buf, cros, 8192) == 0);
    CHECK(call("exelvision.put_exeldisk", cros, 4096, msg, sizeof msg) == OPE_FAILED);

    // L6
    reset_loader();
    ld_timeout = true;
    msg[0] = 0;
    CHECK(call("exelvision.put_cros", cros, 8192, msg, sizeof msg) == OPE_FAILED && strstr(msg, "timeout"));

    // L7
    api.abi_major = U2A_ABI_MAJOR + 1;
    CHECK(exelvision_register(&api, &rec) != 0);

    printf(fails ? "test_exelvision: FAILED\n" : "test_exelvision: ok\n");
    return fails ? 1 : 0;
}
