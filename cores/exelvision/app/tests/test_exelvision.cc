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
//   K1  the menu's table of the C64 keys is the generator's text
//   M1  the cartridge: sizes 8192, 16384, 32256 and 32768 load at the start of the slot (32256 bytes at most) with the rest FF, the machine is held while the bytes go in and
//       let go afterwards; another size and a missing file are refused, nothing is loaded; ejecting fills the slot with FF; the state names the file
//   M2  the tape: the file goes into the tape window of the DDR2 (0x80000), cfg.tape_len holds its length, the deck rewinds; too long and empty are refused; eject sets length 0
//   M3  the Exelmemoire: with the setting on, the file is read into the machine at the first poll; a change of the program (memo.writes) is written to the file when it has stood
//       for a poll; no change, no write; the setting off reads the file again next time. Negative control: with the write switched off (exelvision_memo_break) the check
//       "the file holds what the machine holds" fails, as it must
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "libapi.h"
#include "libfmt.h"
#include "core_hooks.h"
#include "drvtab.h"

extern "C" int exelvision_register(const LibApi *api, LibRecord *out);
extern "C" void exelvision_rom_expect(int which, const char *sha1_hex);
extern "C" void exelvision_memo_break(int on);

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
static uint8_t tape_win[0x20000];
static bool tape_seen;
static uint8_t memo_ram[16384];              // the Exelmemoire's RAM behind its second port
static uint16_t memo_ad = 0;
static uint8_t io_rd(uint32_t r)
{
    if (r == off(DRV_memo_data_ADDR)) { return memo_ram[memo_ad++ & 16383]; }
    if (r == off(DRV_machine_status_ADDR)) {
        return ld_timeout ? 0x10 : 0;
    }
    return r < sizeof regs ? regs[r] : 0;
}
static void io_wr(uint32_t r, uint8_t v)
{
    if (r == off(DRV_memo_data_ADDR)) { memo_ram[memo_ad++ & 16383] = v; regs[off(DRV_memo_writes_ADDR)]++; }
    else if (r == off(DRV_memo_addr_ADDR)) { memo_ad = (uint16_t)((memo_ad & 0xFF00) | v); }
    else if (r == off(DRV_memo_addr_ADDR) + 1) { memo_ad = (uint16_t)((memo_ad & 0x00FF) | (v << 8)); }
    else if (r == off(DRV_load_sel_ADDR)) { ld_sel = v & 7; }
    else if (r == off(DRV_load_addr_ADDR)) { ld_addr = (uint16_t)((ld_addr & 0xFF00) | v); }
    else if (r == off(DRV_load_addr_ADDR) + 1) { ld_addr = (uint16_t)((ld_addr & 0x00FF) | (v << 8)); }
    else if (r == off(DRV_load_data_ADDR)) { ld_mem[ld_sel][ld_addr++] = v; ld_n[ld_sel]++; }
    else if (r < sizeof regs) { regs[r] = v; }
}
static void io_ddr_write(uint32_t o, const void *p, uint32_t n) {
    if (o >= 0x01080000 && o + n <= 0x01080000 + sizeof tape_win) { memcpy(tape_win + (o - 0x01080000), p, n); tape_seen = true; return; }
    ddr_off = o; ddr_len = n; memcpy(ddr_buf, p, n < sizeof ddr_buf ? n : sizeof ddr_buf); }
static void io_video_format(uint8_t) { video_format_calls++; }
static void board_video_set_system(int sys) { board_sys = sys; }

// a small file medium: the files by path, with what a save wrote
struct FakeFile { char path[96]; uint8_t *data; uint32_t n; };
static FakeFile files[8];
static int saves;
static FakeFile *ffind(const char *p) { for (auto &f : files) { if (f.data && strcmp(f.path, p) == 0) { return &f; } } return nullptr; }
static void fput(const char *p, const uint8_t *d, uint32_t n)
{
    FakeFile *f = ffind(p);
    if (!f) { for (auto &x : files) { if (!x.data) { f = &x; break; } } }
    free(f->data);
    f->data = (uint8_t *)malloc(n ? n : 1);
    memcpy(f->data, d, n);
    f->n = n;
    snprintf(f->path, sizeof f->path, "%s", p);
}
static bool fs_stat(const char *p, uint64_t *sz, bool *dir) { FakeFile *f = ffind(p); if (!f) { return false; } *sz = f->n; *dir = false; return true; }
static SvcFile *fs_open(const char *p, bool) { return (SvcFile *)ffind(p); }
static bool fs_read(SvcFile *h, uint64_t o, void *b, uint32_t n) { FakeFile *f = (FakeFile *)h; if (o + n > f->n) { return false; } memcpy(b, f->data + o, n); return true; }
static void fs_close(SvcFile *) {}
static bool fs_save(const char *p, const void *b, uint32_t n) { fput(p, (const uint8_t *)b, n); saves++; return true; }
static bool ctx_core_folder(const char *, char *out, int n) { snprintf(out, (size_t)n, "/usb0/cores/exelvision"); return true; }

static char dlg_title[80], dlg_text[2048];
static void dlg_message(const char *t, const char *x) { snprintf(dlg_title, sizeof dlg_title, "%s", t); snprintf(dlg_text, sizeof dlg_text, "%s", x); }
static LibRecord rec;
static int call(const char *name, const uint8_t *data, uint32_t n, char *msg, int msglen);
static int call_path(const char *name, const char *path, char *msg, int msglen)
{
    OpArgs a;
    OpOut o;
    memset(&a, 0, sizeof a);
    memset(&o, 0, sizeof o);
    a.n = 1;
    a.sv[0] = path;
    o.msg = msg;
    o.msglen = msglen;
    for (int i = 0; i < rec.nops; i++) {
        if (strcmp(rec.ops[i].name, name) == 0) {
            return rec.ops[i].fn(0, a, o);
        }
    }
    return -1000;
}
static int call0(const char *name, char *msg, int msglen) { return call(name, nullptr, 0, msg, msglen); }
static const char *state(const char *name)
{
    for (int i = 0; i < rec.nstates; i++) {
        if (strcmp(rec.states[i].name, name) == 0) {
            return rec.states[i].get(0);
        }
    }
    return "?";
}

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
    SvcFs fs;
    SvcCtx ctx;
    SvcDlg dlg;
    LibApi api;
    memset(&io, 0, sizeof io);
    memset(&board, 0, sizeof board);
    memset(&fs, 0, sizeof fs);
    memset(&ctx, 0, sizeof ctx);
    memset(&dlg, 0, sizeof dlg);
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
    fs.size = sizeof fs;
    fs.stat = fs_stat; fs.open = fs_open; fs.read = fs_read; fs.close = fs_close; fs.save = fs_save;
    ctx.size = sizeof ctx;
    ctx.core_folder = ctx_core_folder;
    api.fs = &fs;
    api.ctx = &ctx;
    dlg.size = sizeof dlg;
    dlg.message = dlg_message;
    api.dlg = &dlg;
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
    CHECK(rec.nops == 13 && found == 5);
    CHECK(rec.nstates == 4 && strcmp(rec.states[0].name, "exelvision.frames") == 0);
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

    // M1
    static uint8_t img[32768], ff[32768];
    memset(ff, 0xFF, sizeof ff);
    const uint32_t sizes[] = { 8192, 16384, 32256, 32768 };
    for (uint32_t sz : sizes) {
        pattern(img, (int)sz, (int)(sz >> 12));
        fput("/usb0/games/cart.rom", img, sz);
        memset(ld_mem[2], 0x55, sizeof ld_mem[2]);
        reset_loader();
        regs[ctrl] = 0x00;
        msg[0] = 0;
        const uint32_t kept = sz < 32256 ? sz : 32256;
        CHECK(call_path("exelvision.cart_load", "/usb0/games/cart.rom", msg, sizeof msg) == OPE_OK);
        CHECK(memcmp(ld_mem[2], img, kept) == 0 && memcmp(ld_mem[2] + kept, ff + kept, 32768 - kept) == 0);
        CHECK((regs[ctrl] & 1) == 0 && strcmp(state("exelvision.cart"), "cart.rom") == 0);
    }
    pattern(img, 10000, 1);
    fput("/usb0/games/odd.rom", img, 10000);
    reset_loader();
    memset(ld_mem[2], 0x55, 16);
    CHECK(call_path("exelvision.cart_load", "/usb0/games/odd.rom", msg, sizeof msg) == OPE_FAILED && strstr(msg, "8192") && ld_n[2] == 0 && ld_mem[2][0] == 0x55);
    CHECK(call_path("exelvision.cart_load", "/usb0/games/none.rom", msg, sizeof msg) == OPE_FAILED && ld_n[2] == 0);
    CHECK(call0("exelvision.cart_eject", msg, sizeof msg) == OPE_OK && memcmp(ld_mem[2], ff, 32768) == 0 && strcmp(state("exelvision.cart"), "Empty") == 0);

    // M2
    static uint8_t k7[0x20000];
    pattern(k7, 0x20000, 9);
    fput("/usb0/tapes/game.k7", k7, 70000);
    msg[0] = 0;
    CHECK(call_path("exelvision.tape_load", "/usb0/tapes/game.k7", msg, sizeof msg) == OPE_OK && tape_seen && memcmp(tape_win, k7, 70000) == 0);
    const uint32_t tl = off(DRV_cfg_tape_len_ADDR);
    CHECK((uint32_t)(regs[tl] | regs[tl + 1] << 8 | regs[tl + 2] << 16 | regs[tl + 3] << 24) == 70000);
    CHECK(regs[off(DRV_keys_k7ctl_ADDR)] == 2 && strcmp(state("exelvision.tape"), "game.k7") == 0);
    CHECK(call0("exelvision.tape_play", msg, sizeof msg) == OPE_OK && regs[off(DRV_keys_k7ctl_ADDR)] == 1);
    fput("/usb0/tapes/big.k7", k7, 0x20000);
    fput("/usb0/tapes/empty.k7", k7, 0);
    CHECK(call_path("exelvision.tape_load", "/usb0/tapes/empty.k7", msg, sizeof msg) == OPE_FAILED);
    CHECK(call_path("exelvision.tape_load", "/usb0/tapes/big.k7", msg, sizeof msg) == OPE_OK && (regs[tl + 2] | regs[tl + 3] << 8) == 2);
    CHECK(call0("exelvision.tape_eject", msg, sizeof msg) == OPE_OK && regs[tl] == 0 && regs[tl + 1] == 0 && regs[tl + 2] == 0 && strcmp(state("exelvision.tape"), "Empty") == 0);

    // M3
    static uint8_t memo_file[16384];
    pattern(memo_file, 16384, 3);
    fput("/usb0/cores/exelvision/exelmemoire.mem", memo_file, 16384);
    regs[off(DRV_cfg_flags0_ADDR)] = 0x00;
    memset(memo_ram, 0, sizeof memo_ram);
    CHECK(call0("exelvision.poll", msg, sizeof msg) == OPE_OK && memo_ram[5] == 0 && strcmp(state("exelvision.memo"), "Off") == 0);       // off: nothing read
    regs[off(DRV_cfg_flags0_ADDR)] = 0x02;
    saves = 0;
    CHECK(call0("exelvision.poll", msg, sizeof msg) == OPE_OK && memcmp(memo_ram, memo_file, 16384) == 0);                                  // read at the first poll
    CHECK(call0("exelvision.poll", msg, sizeof msg) == OPE_OK && saves == 0);                                                              // what the loading wrote is no change
    // the program writes: one poll sees the change, the next finds it stood still and saves
    memo_ad = 100;
    uint8_t *wr = &regs[off(DRV_memo_writes_ADDR)];
    memo_ram[100] ^= 0xA5; (*wr)++;
    call0("exelvision.poll", msg, sizeof msg);
    CHECK(saves == 0 && strstr(state("exelvision.memo"), "not saved"));
    call0("exelvision.poll", msg, sizeof msg);
    FakeFile *mf = ffind("/usb0/cores/exelvision/exelmemoire.mem");
    CHECK(saves == 1 && mf && mf->n == 16384 && memcmp(mf->data, memo_ram, 16384) == 0);                                                   // the file holds what the machine holds
    call0("exelvision.poll", msg, sizeof msg);
    CHECK(saves == 1);                                                                                                                       // no change, no write
    // negative control: a build that does not write the file must fail the check above
    exelvision_memo_break(1);
    memo_ram[200] ^= 0x5A; (*wr)++;
    call0("exelvision.poll", msg, sizeof msg);
    call0("exelvision.poll", msg, sizeof msg);
    mf = ffind("/usb0/cores/exelvision/exelmemoire.mem");
    CHECK(!(mf && memcmp(mf->data, memo_ram, 16384) == 0));                                                                                 // the control fails, as it must
    exelvision_memo_break(0);
    // the setting off and on again: the file is read again
    regs[off(DRV_cfg_flags0_ADDR)] = 0x00;
    call0("exelvision.poll", msg, sizeof msg);
    memset(memo_ram, 0, sizeof memo_ram);
    regs[off(DRV_cfg_flags0_ADDR)] = 0x02;
    call0("exelvision.poll", msg, sizeof msg);
    CHECK(memcmp(memo_ram, mf->data, 16384) == 0);

    // K1 (S6): the menu's table of the C64 keys comes from the generator's table
    CHECK(call0("exelvision.keytable", msg, sizeof msg) == OPE_OK && strstr(dlg_text, "RUN/STOP    -> ESC") && strstr(dlg_text, "C=          -> FCT") && strstr(dlg_text, "SHIFT: LEFT"));

    // L7
    api.abi_major = U2A_ABI_MAJOR + 1;
    CHECK(exelvision_register(&api, &rec) != 0);

    printf(fails ? "test_exelvision: FAILED\n" : "test_exelvision: ok\n");
    return fails ? 1 : 0;
}
