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
//   L8  the 7042 (D13): made of the 7041 when the 7041 is put, byte for byte what the source core's tools/hacer_7042.py makes of the same bytes (a synthetic 7041, app/tools/gen_7042.py);
//       the Exeltel's own ROMs (7040, the 64 KB system ROM of the Exeltel or the Amper, the speech ROM): size and SHA-1 checked, the 7040 through the loader (select 4), the other two
//       into the DDR2 window at 0x40000 and 0xA0000
//   M1  the cartridge: sizes 8192, 16384, 32256 and 32768 load at the start of the slot (32256 bytes at most) with the rest FF, the machine is held while the bytes go in and
//       let go afterwards; another size and a missing file are refused, nothing is loaded; ejecting fills the slot with FF; the state names the file
//   M2  the tape: the file goes into the tape window of the DDR2 (0x80000), cfg.tape_len holds its length, the deck rewinds; too long and empty are refused; eject sets length 0
//   R1  the tape recorder (S9): a recording of the symbols the gateware writes for a .k7 (two blocks, made here by the rules of the ROM's write routine) is decoded into the same .k7 file
//       byte for byte, saved as save_000.k7 in the core's folder and put in the deck; stop without start, a window that was full and an empty recording are refused; the next save is save_001.k7
//   D1  the EXL135 disk (S10): a .fd of 655,360 bytes goes into the window at 0xC0000 with the mount bits; another size is refused; a block the controller writes (dsk.writes moves, the
//       window changes) is written back to the file one poll after it has stood; after an eject and a new load (a reset of the machine takes the same path) the file holds the change;
//       a write protected file is not written; the eject writes back first. Negative control: with the write-back switched off (exelvision_disk_break) the check "the file holds the window" fails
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
#include "golden7042.inc"

extern "C" int exelvision_register(const LibApi *api, LibRecord *out);
extern "C" void exelvision_rom_expect(int which, const char *sha1_hex);
extern "C" void exelvision_memo_break(int on);
extern "C" void exelvision_disk_break(int on);
extern "C" void exelvision_sha1_hex(const uint8_t *d, uint32_t n, char *out41);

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
static uint8_t dwin[0x1A0000];                // the machine's window of the DDR2: offset 0x01000000 of the app's address space
static uint8_t rec_flags;                     // rec.status of the fake gateware
static uint32_t rec_n;                        // rec.count
static bool tape_seen;
static uint8_t memo_ram[16384];              // the Exelmemoire's RAM behind its second port
static uint16_t memo_ad = 0;
static uint8_t io_rd(uint32_t r)
{
    if (r == off(DRV_memo_data_ADDR)) { return memo_ram[memo_ad++ & 16383]; }
    if (r == off(DRV_rec_status_ADDR)) { return rec_flags; }
    if (r >= off(DRV_rec_count_ADDR) && r < off(DRV_rec_count_ADDR) + 3) { return (uint8_t)(rec_n >> (8 * (r - off(DRV_rec_count_ADDR)))); }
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
static void io_ddr_read(uint32_t o, void *p, uint32_t n) { memset(p, 0, n); if (o >= 0x01000000 && o + n <= 0x01000000 + sizeof dwin) { memcpy(p, dwin + (o - 0x01000000), n); } }
static void io_ddr_write(uint32_t o, const void *p, uint32_t n) {
    if (o >= 0x01000000 && o + n <= 0x01000000 + sizeof dwin) { memcpy(dwin + (o - 0x01000000), p, n); }
    if (o >= 0x01080000 && o + n <= 0x01080000 + sizeof tape_win) { memcpy(tape_win + (o - 0x01080000), p, n); tape_seen = true; return; }
    ddr_off = o; ddr_len = n; memcpy(ddr_buf, p, n < sizeof ddr_buf ? n : sizeof ddr_buf); }
static void io_video_format(uint8_t) { video_format_calls++; }
static void board_video_set_system(int sys) { board_sys = sys; }

// a small file medium: the files by path, with what a save wrote
struct FakeFile { char path[96]; uint8_t *data; uint32_t n; };
static FakeFile files[32];
static int saves, writes_n;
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
static bool ro_files;                         // the fake medium holds its files write protected
static SvcFile *fs_open(const char *p, bool) { return (SvcFile *)ffind(p); }
static bool fs_write(SvcFile *h, uint64_t o, const void *b, uint32_t n) { FakeFile *f = (FakeFile *)h; if (ro_files || o + n > f->n) { return false; } memcpy(f->data + o, b, n); writes_n++; return true; }
static bool fs_writable(SvcFile *) { return !ro_files; }
static bool fs_sync(SvcFile *) { return true; }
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
    io.ddr_read = io_ddr_read;
    io.video_format = io_video_format;
    board.size = sizeof board;
    board.video_set_system = board_video_set_system;
    api.struct_size = sizeof api;
    api.abi_major = U2A_ABI_MAJOR;
    api.abi_minor = U2A_BASE_MINOR;
    fs.size = sizeof fs;
    fs.stat = fs_stat; fs.open = fs_open; fs.read = fs_read; fs.close = fs_close; fs.save = fs_save; fs.write = fs_write; fs.writable = fs_writable; fs.sync = fs_sync;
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
    CHECK(rec.nops == 20 && found == 5);
    CHECK(rec.nstates == 5 && strcmp(rec.states[0].name, "exelvision.frames") == 0);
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
    // the 7041 of the test is the synthetic one of golden7042.inc (the 7042 is made of it: D13)
    const char *sha20 = "5a324345d8bbcf8c242c3774ef46ea31dc0b666f";
    static char sha41[41];
    exelvision_sha1_hex(golden_7041, 4096, sha41);
    exelvision_rom_expect(0, sha20);
    exelvision_rom_expect(1, sha41);
    reset_loader();
    CHECK(call("exelvision.put_7020", buf, 2048, msg, sizeof msg) == OPE_OK && ld_n[0] == 2048 && memcmp(ld_mem[0], buf, 2048) == 0);
    memcpy(buf, golden_7041, 4096);
    CHECK(call("exelvision.put_7041", buf, 4096, msg, sizeof msg) == OPE_OK && ld_n[1] == 4096 && memcmp(ld_mem[1], buf, 4096) == 0);
    // the 7042 is made of it, and is what the author's script makes of the same bytes (L8)
    CHECK(ld_n[5] == 4096 && memcmp(ld_mem[5], golden_7042, 4096) == 0);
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

    // L8: the Exeltel's own ROMs, with test patterns as the dumps (their SHA-1 are set through the seam of the SHA-1 of the table: here the real values are refused, as for L4)
    static uint8_t rom64[65536];
    pattern(rom64, 65536, 1);
    msg[0] = 0;
    CHECK(call("exelvision.put_exeltel", rom64, 65536, msg, sizeof msg) == OPE_FAILED && strstr(msg, "2cb4c784fba3aec52770999bb99a9a303269bf89") && strstr(msg, "3bff16542f8ac55b9841084ea38034132459facb"));
    CHECK(call("exelvision.put_exeltel", rom64, 1000, msg, sizeof msg) == OPE_FAILED && strstr(msg, "65536"));
    CHECK(call("exelvision.put_speechrom", rom64, 16384, msg, sizeof msg) == OPE_FAILED && strstr(msg, "03863087a071b8f22d36a52d18243f1c33e17ff7"));
    CHECK(call("exelvision.put_7040", rom64, 4096, msg, sizeof msg) == OPE_FAILED && strstr(msg, "442a852eb68ef78974733d169084752a131de23d") && ld_n[4] == 0);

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

    // R1 (S9): the recorder's symbols for a .k7 of two blocks, as the gateware writes them (4 symbols for a bit, a gap after a block), decoded and saved
    static uint8_t tape_in[1024];
    uint32_t tn = 0;
    {
        const uint8_t hdr[2][4] = { { 'T', 'S', 'E', 'T' }, { 'A', 'T', 'A', 'D' } };
        const uint16_t start[2] = { 0x2000, 0x3000 };
        const uint8_t dlen[2] = { 20, 33 };
        for (int b = 0; b < 2; b++) {
            for (int i = 0; i < 255; i++) { tape_in[tn++] = 0x55; }
            tape_in[tn++] = 0x70;
            for (int i = 0; i < 4; i++) { tape_in[tn++] = hdr[b][i]; }
            tape_in[tn++] = (uint8_t)(b + 1);
            const uint16_t fin = (uint16_t)(start[b] + dlen[b] - 3);
            tape_in[tn++] = (uint8_t)fin; tape_in[tn++] = (uint8_t)(fin >> 8); tape_in[tn++] = (uint8_t)start[b]; tape_in[tn++] = (uint8_t)(start[b] >> 8);
            for (int i = 0; i < dlen[b]; i++) { tape_in[tn++] = (uint8_t)(i * 37 + 5 + b); }
        }
    }
    const uint32_t REC_OFF = 0x01160000 - 0x01000000;
    auto rec_symbol = [&](uint32_t i, unsigned v) { dwin[REC_OFF + (i >> 2)] = (uint8_t)((dwin[REC_OFF + (i >> 2)] & ~(3u << (2 * (i & 3)))) | v << (2 * (i & 3))); };
    memset(dwin + REC_OFF, 0xFF, 0x40000);
    uint32_t ns = 0;
    for (uint32_t i = 0; i < tn; i++) {
        if (i && (i == 255 + 1 + 9 + 20 )) { rec_symbol(ns++, 2); }                    // the gap between the blocks
        for (int bit = 7; bit >= 0; bit--) { for (int k = 0; k < 4; k++) { rec_symbol(ns++, (tape_in[i] >> bit) & 1); } }
    }
    rec_n = ns; rec_flags = 0;
    msg[0] = 0;
    CHECK(call0("exelvision.tape_save", msg, sizeof msg) == OPE_FAILED && strstr(msg, "Start the recording"));                                  // stop without start
    CHECK(call0("exelvision.tape_rec", msg, sizeof msg) == OPE_OK && regs[off(DRV_keys_k7ctl_ADDR)] == 4 && strcmp(state("exelvision.tape"), "Recording") == 0);
    rec_flags = 2;                                                                                                                            // the window was full
    CHECK(call0("exelvision.tape_save", msg, sizeof msg) == OPE_FAILED && strstr(msg, "full") && !ffind("/usb0/cores/exelvision/save_000.k7"));
    rec_flags = 0;
    call0("exelvision.tape_rec", msg, sizeof msg);
    rec_n = 0;
    CHECK(call0("exelvision.tape_save", msg, sizeof msg) == OPE_FAILED && strstr(msg, "Nothing was recorded"));
    rec_n = ns;
    call0("exelvision.tape_rec", msg, sizeof msg);
    msg[0] = 0;
    CHECK(call0("exelvision.tape_save", msg, sizeof msg) == OPE_OK && regs[off(DRV_keys_k7ctl_ADDR)] == 2);
    FakeFile *sf = ffind("/usb0/cores/exelvision/save_000.k7");
    CHECK(sf && sf->n == tn && memcmp(sf->data, tape_in, tn) == 0);                                                                         // the file is the tape, byte for byte
    CHECK(strcmp(state("exelvision.tape"), "save_000.k7") == 0 && memcmp(tape_win, tape_in, tn) == 0 && (uint32_t)(regs[tl] | regs[tl + 1] << 8) == tn);   // and the tape in the deck
    call0("exelvision.tape_rec", msg, sizeof msg);
    CHECK(call0("exelvision.tape_save", msg, sizeof msg) == OPE_OK && ffind("/usb0/cores/exelvision/save_001.k7") && ffind("/usb0/cores/exelvision/save_001.k7")->n == tn);

    // D1 (S10): the EXL135's image
    static uint8_t fd[655360];
    for (uint32_t i = 0; i < sizeof fd; i++) { fd[i] = (uint8_t)(i * 7 + (i >> 8) * 13 + 3); }
    fput("/usb0/disks/game.fd", fd, sizeof fd);
    fput("/usb0/disks/short.fd", fd, 100000);
    const uint32_t DOFF = 0xC0000;
    const uint32_t f2 = off(DRV_cfg_flags2_ADDR);
    msg[0] = 0;
    CHECK(call_path("exelvision.disk_load", "/usb0/disks/short.fd", msg, sizeof msg) == OPE_FAILED && strstr(msg, "655360") && regs[f2] == 0);
    CHECK(call_path("exelvision.disk_load", "/usb0/disks/game.fd", msg, sizeof msg) == OPE_OK && memcmp(dwin + DOFF, fd, sizeof fd) == 0 && regs[f2] == 1 && strcmp(state("exelvision.disk"), "game.fd") == 0);
    // the controller writes a block: the window changes and dsk.writes moves
    uint8_t *dw = &regs[off(DRV_dsk_writes_ADDR)];
    memset(dwin + DOFF + 183 * 256, 0xA5, 256); (*dw)++;
    writes_n = 0;
    call0("exelvision.poll", msg, sizeof msg);
    CHECK(writes_n == 0 && strstr(state("exelvision.disk"), "not saved yet"));
    call0("exelvision.poll", msg, sizeof msg);
    FakeFile *df = ffind("/usb0/disks/game.fd");
    CHECK(writes_n > 0 && df && memcmp(df->data, dwin + DOFF, sizeof fd) == 0 && strcmp(state("exelvision.disk"), "game.fd") == 0);          // the file holds the window
    call0("exelvision.poll", msg, sizeof msg);
    const int wn = writes_n;
    call0("exelvision.poll", msg, sizeof msg);
    CHECK(writes_n == wn);                                                                                                                  // no change, no write
    // eject and load again (what a reset of the machine takes too): the change is in the file and comes back into the window
    CHECK(call0("exelvision.disk_eject", msg, sizeof msg) == OPE_OK && regs[f2] == 0 && strcmp(state("exelvision.disk"), "Empty") == 0);
    memset(dwin + DOFF, 0, sizeof fd);
    CHECK(call_path("exelvision.disk_load", "/usb0/disks/game.fd", msg, sizeof msg) == OPE_OK && dwin[DOFF + 183 * 256] == 0xA5 && dwin[DOFF + 183 * 256 + 255] == 0xA5 && dwin[DOFF + 182 * 256] == df->data[182 * 256]);
    // the eject writes back first
    memset(dwin + DOFF + 10 * 256, 0x3C, 256); (*dw)++;
    call0("exelvision.poll", msg, sizeof msg);                                                                                              // the change is seen, not yet written
    CHECK(call0("exelvision.disk_eject", msg, sizeof msg) == OPE_OK && df->data[10 * 256] == 0x3C);
    // write protected: no write-back, the state says so
    ro_files = true;
    CHECK(call_path("exelvision.disk_load", "/usb0/disks/game.fd", msg, sizeof msg) == OPE_OK && regs[f2] == 3 && strstr(state("exelvision.disk"), "write protected"));
    writes_n = 0;
    memset(dwin + DOFF + 20 * 256, 0x77, 256); (*dw)++;
    call0("exelvision.poll", msg, sizeof msg); call0("exelvision.poll", msg, sizeof msg);
    CHECK(writes_n == 0 && df->data[20 * 256] != 0x77);
    ro_files = false;
    call0("exelvision.disk_eject", msg, sizeof msg);
    // negative control: a build that does not write the image back must fail the check "the file holds the window"
    CHECK(call_path("exelvision.disk_load", "/usb0/disks/game.fd", msg, sizeof msg) == OPE_OK);
    exelvision_disk_break(1);
    memset(dwin + DOFF + 30 * 256, 0x66, 256); (*dw)++;
    call0("exelvision.poll", msg, sizeof msg); call0("exelvision.poll", msg, sizeof msg);
    CHECK(!(memcmp(df->data, dwin + DOFF, sizeof fd) == 0));                                                                                // the control fails, as it must
    exelvision_disk_break(0);

    // K1 (S6): the menu's table of the C64 keys comes from the generator's table
    CHECK(call0("exelvision.keytable", msg, sizeof msg) == OPE_OK && strstr(dlg_text, "RUN/STOP    -> ESC") && strstr(dlg_text, "DEL         -> LEFT, DEL   SHIFT: DEL") && strstr(dlg_text, "C=          -> FCT") && strstr(dlg_text, "SHIFT: LEFT"));

    // L7
    api.abi_major = U2A_ABI_MAJOR + 1;
    CHECK(exelvision_register(&api, &rec) != 0);

    printf(fails ? "test_exelvision: FAILED\n" : "test_exelvision: ok\n");
    return fails ? 1 : 0;
}
