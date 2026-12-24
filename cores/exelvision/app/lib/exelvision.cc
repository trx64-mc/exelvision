// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/app/lib/example.cc), changed for the Exelvision core (T353). Owned by this core, yours to change; it is not part of
// the host contract.
// What this file fixes: a picture of W x H = 384 x 288 RGB565 pixels, rows of W x 2 bytes packed (the host's stride, the same numbers as app/desc.toml [video] w and h
// and the frame writer's COLS and LINES in layer2_exelvision.v).
//
// The code of the Exelvision core (the library `exelvision` of app/sdk.toml, the hooks desc.toml names): the core hooks, the operations that put the person's ROMs
// into the machine, one more that saves the picture, one state.
//   init, release       hold the machine and let it go (CTRL b0): the base's Reset and Restart Core hold and release with these two calls
//   exelvision.put_7020, put_7041   the machine's two CPUs' internal ROMs (T353 D8): the size and the SHA-1 are checked, a file that is not the dump is refused
//                       with the SHA-1 the machine expects; the bytes go into the machine through the loader registers (load.sel, load.addr, load.data)
//   exelvision.put_cros the Exelmemoire's CROS (8 KB), through the loader; exelvision.put_exeldisk the EXL135's boot ROM (8 KB), into the DDR2 window of the machine
//   exelvision.save     the picture on the screen as a BMP file shot_NNN.bmp in the core's folder (cores/exelvision/ beside the .cor, on the USB stick
//                       or the SD card it was started from): file access through the base (svc fs), the frame buffer through the DDR2 window (svc io)
//   exelvision.frames   the frame counter of the gateware (machine.frames): it rises while the picture runs and stands while the menu has it frozen
// The keyboard is the base's rawkeys engine (app/desc.toml [rawkeys]); the settings are bound to the registers cfg.flags0 and cfg.flags1 (reg_bind), so the library has no
// code for them. Every operation is reachable over the network as every operation of the app is (the base's REST service: GET /v1/state, POST /v1/ops).
// The registers are named by the driver table the SDK generates from gateware.toml (DRV_<block>_<property>_ADDR), relative to the core window.
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "libapi.h"
#include "libfmt.h"
#include "core_hooks.h"
#include "drvtab.h"
#include "bmp.h"

namespace {

const LibApi *g_api;

enum { W = 384, H = 288, ROW = W * 2, DDR_WINDOW = 0x01000000 };
// the machine's own window of the DDR2 (exelvision_ddr.v BASE 0x02000000): the app's ddr_write offset is the address minus DDR_WINDOW
enum { MACHINE_WIN = 0x02000000 - DDR_WINDOW, WIN_EXELDISK = 0x12000 };
enum { LD_ROM7020 = 0, LD_ROM7041 = 1, LD_CART = 2, LD_CROS = 3 };
uint8_t g_file[BMP565_HEADER + ROW * H];
char g_frames[16];

uint32_t reg(uint32_t addr) { return addr - DRV_ident_ADDR; }

uint32_t rd32(uint32_t addr)
{
    uint32_t v = 0;
    for (int i = 3; i >= 0; i--) {
        v = (v << 8) | g_api->io->rd(reg(addr) + (uint32_t)i);
    }
    return v;
}

int fail(OpOut &o, const char *why)
{
    int p = 0;
    str_add(o.msg, o.msglen, &p, why);
    return OPE_FAILED;
}

int save(CoreCtx *, const OpArgs &, OpOut &o)
{
    if (!g_api->io || !g_api->ctx || !g_api->fs) {
        return fail(o, "No register window or file service");
    }
    const uint8_t latest = g_api->io->rd(reg(DRV_video_fb_latest_ADDR));
    if (!(latest & 0x80)) {
        return fail(o, "No complete frame yet");
    }
    const uint32_t base = rd32(DRV_video_fb_base_ADDR), stride = rd32(DRV_video_fb_stride_ADDR);
    if (base < DDR_WINDOW) {
        return fail(o, "The frame buffer lies below the DDR2 window");
    }
    const uint32_t off = base - DDR_WINDOW + (latest & 3u) * stride;
    const uint32_t size = bmp565_header(g_file, W, H);
    for (int y = 0; y < H; y++) {
        g_api->io->ddr_read(off + (uint32_t)y * ROW, g_file + BMP565_HEADER + (H - 1 - y) * ROW, ROW);
    }
    char dir[200], path[240];
    if (!g_api->ctx->core_folder(nullptr, dir, sizeof dir)) {
        return fail(o, "Not started from a .cor: no core folder");
    }
    for (uint32_t n = 0; n < 1000; n++) {
        int p = 0;
        str_add(path, sizeof path, &p, dir);
        str_add(path, sizeof path, &p, "/shot_");
        str_num(path, sizeof path, &p, n, 3);
        str_add(path, sizeof path, &p, ".bmp");
        uint64_t sz;
        bool isdir;
        if (g_api->fs->stat(path, &sz, &isdir)) {
            continue;
        }
        if (!g_api->fs->save(path, g_file, size)) {
            return fail(o, "The medium refused the file");
        }
        int q = 0;
        str_add(o.msg, o.msglen, &q, "Saved ");
        str_add(o.msg, o.msglen, &q, path);
        return OPE_OK;
    }
    return fail(o, "shot_000.bmp to shot_999.bmp exist already");
}

// ---- SHA-1 (FIPS 180-4), for the check of the two ROMs the machine does not start without
struct Sha1 {
    uint32_t h[5];
    uint8_t buf[64];
    uint32_t n, total;
};
uint32_t rol(uint32_t v, int s) { return (v << s) | (v >> (32 - s)); }
void sha1_block(Sha1 &c, const uint8_t *p)
{
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
    }
    for (int i = 16; i < 80; i++) {
        w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    uint32_t a = c.h[0], b = c.h[1], cc = c.h[2], d = c.h[3], e = c.h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20) { f = (b & cc) | (~b & d); k = 0x5A827999u; }
        else if (i < 40) { f = b ^ cc ^ d; k = 0x6ED9EBA1u; }
        else if (i < 60) { f = (b & cc) | (b & d) | (cc & d); k = 0x8F1BBCDCu; }
        else { f = b ^ cc ^ d; k = 0xCA62C1D6u; }
        const uint32_t t = rol(a, 5) + f + e + k + w[i];
        e = d; d = cc; cc = rol(b, 30); b = a; a = t;
    }
    c.h[0] += a; c.h[1] += b; c.h[2] += cc; c.h[3] += d; c.h[4] += e;
}
void sha1(const uint8_t *data, uint32_t len, uint8_t out[20])
{
    Sha1 c;
    c.h[0] = 0x67452301u; c.h[1] = 0xEFCDAB89u; c.h[2] = 0x98BADCFEu; c.h[3] = 0x10325476u; c.h[4] = 0xC3D2E1F0u;
    uint32_t i = 0;
    for (; i + 64 <= len; i += 64) {
        sha1_block(c, data + i);
    }
    uint8_t last[128];
    const uint32_t rest = len - i;
    memcpy(last, data + i, rest);
    last[rest] = 0x80;
    const uint32_t padded = rest + 1 + 8 <= 64 ? 64 : 128;
    memset(last + rest + 1, 0, padded - rest - 1);
    const uint64_t bits = (uint64_t)len * 8;
    for (int k = 0; k < 8; k++) {
        last[padded - 1 - k] = (uint8_t)(bits >> (8 * k));
    }
    sha1_block(c, last);
    if (padded == 128) {
        sha1_block(c, last + 64);
    }
    for (int k = 0; k < 20; k++) {
        out[k] = (uint8_t)(c.h[k / 4] >> (24 - 8 * (k % 4)));
    }
}
void hex(char *dst, const uint8_t *h)
{
    static const char d[] = "0123456789abcdef";
    for (int k = 0; k < 20; k++) {
        dst[2 * k] = d[h[k] >> 4];
        dst[2 * k + 1] = d[h[k] & 15];
    }
    dst[40] = 0;
}

// The dumps the machine runs on (T353 D8, MAME's exelv.cpp names exl100in.bin and exl100_7041.bin)
enum { ROM_7020 = 0, ROM_7041 = 1 };
const uint32_t rom_size[2] = { 2048, 4096 };
const char *rom_sha1[2] = { "98a07297dcdacef41c793c197b6496dac1e8e744", "b71d545664a974d8ad39bdf600c5b9884c3efab6" };
const char *rom_name[2] = { "TMS7020 ROM (exl100in.bin)", "TMS7041 ROM (exl100_7041.bin)" };

// the loader of the register block: sel, the address (16 bit) and then the bytes; every write of data waits until the machine has taken the byte
bool load_at(uint8_t sel, uint32_t addr, const uint8_t *d, uint32_t n)
{
    if (!g_api->io) {
        return false;
    }
    g_api->io->wr(reg(DRV_load_sel_ADDR), sel);
    g_api->io->wr(reg(DRV_load_addr_ADDR), (uint8_t)addr);
    g_api->io->wr(reg(DRV_load_addr_ADDR) + 1, (uint8_t)(addr >> 8));
    for (uint32_t i = 0; i < n; i++) {
        g_api->io->wr(reg(DRV_load_data_ADDR), d[i]);
    }
    return !(g_api->io->rd(reg(DRV_machine_status_ADDR)) & 0x10);       // b4: an access timed out
}

bool load(uint8_t sel, const uint8_t *d, uint32_t n) { return load_at(sel, 0, d, n); }

int put_checked(int which, const OpArgs &a, OpOut &o)
{
    if (a.len(0) != rom_size[which]) {
        int p = 0;
        str_add(o.msg, o.msglen, &p, rom_name[which]);
        str_add(o.msg, o.msglen, &p, " must be ");
        str_num(o.msg, o.msglen, &p, rom_size[which], 1);
        str_add(o.msg, o.msglen, &p, " bytes");
        return OPE_FAILED;
    }
    uint8_t h[20];
    sha1(a.p(0), a.len(0), h);
    char got[41];
    hex(got, h);
    if (strcmp(got, rom_sha1[which]) != 0) {
        int p = 0;
        str_add(o.msg, o.msglen, &p, rom_name[which]);
        str_add(o.msg, o.msglen, &p, " is not the dump: SHA-1 ");
        str_add(o.msg, o.msglen, &p, got);
        str_add(o.msg, o.msglen, &p, ", expected ");
        str_add(o.msg, o.msglen, &p, rom_sha1[which]);
        return OPE_FAILED;
    }
    if (!load(which == ROM_7020 ? LD_ROM7020 : LD_ROM7041, a.p(0), a.len(0))) {
        return fail(o, "The machine did not take the ROM (timeout)");
    }
    return OPE_OK;
}
int put_7020(CoreCtx *, const OpArgs &a, OpOut &o) { return put_checked(ROM_7020, a, o); }
int put_7041(CoreCtx *, const OpArgs &a, OpOut &o) { return put_checked(ROM_7041, a, o); }
int put_cros(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (a.len(0) != 8192) {
        return fail(o, "The CROS must be 8192 bytes");
    }
    return load(LD_CROS, a.p(0), a.len(0)) ? OPE_OK : fail(o, "The machine did not take the CROS (timeout)");
}
int put_exeldisk(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (a.len(0) != 8192 || !g_api->io) {
        return fail(o, "The EXL135 boot ROM must be 8192 bytes");
    }
    g_api->io->ddr_write(MACHINE_WIN + WIN_EXELDISK, a.p(0), a.len(0));
    return OPE_OK;
}


int ctrl_hold(bool on, char *msg, int msglen);

// ---- the media (T353 step E). The person's files are read here, through the base's file service; the machine gets them through the loader (the cartridge) or the DDR2
// window (the tape), the Exelmemoire through its second port.
enum { CART_SLOT = 32768, CART_LOADED = 32256, TAPE_MAX = 0x20000, WIN_TAPE = 0x80000, MEMO_SIZE = 16384, CHUNK = 4096 };
uint8_t g_chunk[CHUNK];
char g_cart[64], g_tape[64], g_memo[48];

const char *base_name(const char *path)
{
    const char *b = path;
    for (const char *c = path; *c; c++) {
        if (*c == '/') {
            b = c + 1;
        }
    }
    return b;
}
void copy_name(char *dst, int n, const char *path)
{
    int p = 0;
    str_add(dst, n, &p, base_name(path));
}
// the file of `path` into the sink, chunk by chunk: false when the medium refuses a read
template <typename F> bool read_chunks(const char *path, uint32_t size, F sink)
{
    SvcFile *f = g_api->fs->open(path, false);
    if (!f) {
        return false;
    }
    bool ok = true;
    for (uint32_t off = 0; ok && off < size; off += CHUNK) {
        const uint32_t n = size - off < CHUNK ? size - off : CHUNK;
        ok = g_api->fs->read(f, off, g_chunk, n) && sink(off, g_chunk, n);
    }
    g_api->fs->close(f);
    return ok;
}
// size of a file of the medium, 0 when it is not there
uint32_t file_size(const char *path)
{
    uint64_t sz = 0;
    bool isdir = false;
    return g_api->fs && g_api->fs->stat(path, &sz, &isdir) && !isdir && sz < 0xFFFFFFFFull ? (uint32_t)sz : 0;
}

// The cartridge: 8192, 16384, 32256 or 32768 bytes (MAME's softlist exl100), at the start of the 32 KB the machine keeps; what the file does not fill is FF, as an empty slot
// reads. The first 32256 bytes are loaded (the machine of the source core takes no more). The machine is held while the bytes go in and restarts when it is let go.
bool cart_fill(const char *path, uint32_t size)
{
    static uint8_t ff[CHUNK];
    memset(ff, 0xFF, sizeof ff);
    uint32_t kept = size < CART_LOADED ? size : CART_LOADED;
    bool ok = !path || read_chunks(path, kept, [](uint32_t off, const uint8_t *d, uint32_t n) { return load_at(LD_CART, off, d, n); });
    for (uint32_t off = path ? kept : 0; ok && off < CART_SLOT; off += CHUNK) {
        const uint32_t n = CART_SLOT - off < CHUNK ? CART_SLOT - off : CHUNK;
        ok = load_at(LD_CART, off, ff, n);
    }
    return ok;
}
int cart_load(CoreCtx *, const OpArgs &a, OpOut &o)
{
    const char *path = a.s(0);
    const uint32_t size = file_size(path);
    if (size != 8192 && size != 16384 && size != 32256 && size != 32768) {
        return fail(o, "A cartridge image is 8192, 16384, 32256 or 32768 bytes");
    }
    if (ctrl_hold(true, o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    const bool ok = cart_fill(path, size);
    ctrl_hold(false, o.msg, o.msglen);
    if (!ok) {
        g_cart[0] = 0;
        return fail(o, "The cartridge could not be read or the machine did not take it");
    }
    copy_name(g_cart, sizeof g_cart, path);
    return OPE_OK;
}
int cart_eject(CoreCtx *, const OpArgs &, OpOut &o)
{
    if (ctrl_hold(true, o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    const bool ok = cart_fill(nullptr, 0);
    ctrl_hold(false, o.msg, o.msglen);
    g_cart[0] = 0;
    return ok ? OPE_OK : fail(o, "The machine did not take the empty slot");
}
const char *cart_state(CoreCtx *) { return g_cart[0] ? g_cart : "Empty"; }

// The tape: a .k7 file of up to 128 KB goes into the tape window of the machine's DDR2 (0x80000), its length into cfg.tape_len, and the deck rewinds. PLAY / PAUSE is k7ctl b0.
void k7_button(uint8_t bits) { g_api->io->wr(reg(DRV_keys_k7ctl_ADDR), bits); }
void set_tape_len(uint32_t n)
{
    for (int i = 0; i < 4; i++) {
        g_api->io->wr(reg(DRV_cfg_tape_len_ADDR) + (uint32_t)i, (uint8_t)(n >> (8 * i)));
    }
}
int tape_load(CoreCtx *, const OpArgs &a, OpOut &o)
{
    const char *path = a.s(0);
    const uint32_t size = file_size(path);
    if (size == 0 || size > TAPE_MAX) {
        return fail(o, "A tape file (.k7) is 1 to 131072 bytes");
    }
    const bool ok = read_chunks(path, size, [](uint32_t off, const uint8_t *d, uint32_t n) {
        g_api->io->ddr_write(MACHINE_WIN + WIN_TAPE + off, d, n);
        return true;
    });
    if (!ok) {
        return fail(o, "The tape file could not be read");
    }
    set_tape_len(size);
    k7_button(2);                                                       // rewind
    copy_name(g_tape, sizeof g_tape, path);
    return OPE_OK;
}
int tape_eject(CoreCtx *, const OpArgs &, OpOut &)
{
    set_tape_len(0);
    g_tape[0] = 0;
    return OPE_OK;
}
const char *tape_state(CoreCtx *) { return g_tape[0] ? g_tape : "Empty"; }
int tape_play(CoreCtx *, const OpArgs &, OpOut &) { k7_button(1); return OPE_OK; }
int tape_rewind(CoreCtx *, const OpArgs &, OpOut &) { k7_button(2); return OPE_OK; }

// The Exelmemoire (T353 S11): its 16 KB battery RAM lives in the core's folder as exelmemoire.mem. At the first poll with the Exelmemoire on the file is read into the machine
// (the machine is in reset until then: the poll runs while it is held, the loading happens before the first run of the program); afterwards the poll watches memo.writes and,
// when it has stood for one poll (the 7020 has stopped writing), reads the 16 KB back and writes the file.
enum { MEMO_NEW = 0, MEMO_RUN = 1 };
bool g_memo_break;                         // the negative control of the host test: a build that does not write the file
int g_memo_state = MEMO_NEW;
uint16_t g_memo_seen, g_memo_stable;
bool g_memo_dirty;
bool memo_path(char *path, int n)
{
    char dir[200];
    if (!g_api->ctx || !g_api->ctx->core_folder(nullptr, dir, sizeof dir)) {
        return false;
    }
    int p = 0;
    str_add(path, n, &p, dir);
    str_add(path, n, &p, "/exelmemoire.mem");
    return true;
}
uint16_t memo_writes() { return (uint16_t)(g_api->io->rd(reg(DRV_memo_writes_ADDR)) | g_api->io->rd(reg(DRV_memo_writes_ADDR) + 1) << 8); }
void memo_addr(uint16_t a)
{
    g_api->io->wr(reg(DRV_memo_addr_ADDR), (uint8_t)a);
    g_api->io->wr(reg(DRV_memo_addr_ADDR) + 1, (uint8_t)(a >> 8));
}
bool memo_to_file()
{
    char path[240];
    static uint8_t img[MEMO_SIZE];
    if (!memo_path(path, sizeof path) || !g_api->fs) {
        return false;
    }
    memo_addr(0);
    for (int i = 0; i < MEMO_SIZE; i++) {
        img[i] = g_api->io->rd(reg(DRV_memo_data_ADDR));
    }
    return g_api->fs->save(path, img, MEMO_SIZE);
}
void memo_from_file()
{
    char path[240];
    if (!memo_path(path, sizeof path) || file_size(path) != MEMO_SIZE) {
        return;
    }
    read_chunks(path, MEMO_SIZE, [](uint32_t off, const uint8_t *d, uint32_t n) {
        memo_addr((uint16_t)off);
        for (uint32_t i = 0; i < n; i++) {
            g_api->io->wr(reg(DRV_memo_data_ADDR), d[i]);
        }
        return true;
    });
}
int poll(CoreCtx *, const OpArgs &, OpOut &)
{
    if (!g_api->io || !(g_api->io->rd(reg(DRV_cfg_flags0_ADDR)) & 2)) {
        g_memo_state = MEMO_NEW;                                        // the Exelmemoire is off: the next time it is on, its file is read again
        return OPE_OK;
    }
    if (g_memo_state == MEMO_NEW) {
        memo_from_file();
        g_memo_seen = g_memo_stable = memo_writes();                    // what the loading wrote is not a change of the program's
        g_memo_dirty = false;
        g_memo_state = MEMO_RUN;
        return OPE_OK;
    }
    const uint16_t w = memo_writes();
    if (w != g_memo_seen) {
        g_memo_seen = w;
        g_memo_dirty = true;
    } else if (g_memo_dirty) {
        g_memo_dirty = false;
        if (!g_memo_break) {
            memo_to_file();
        }
    }
    return OPE_OK;
}
const char *memo_state(CoreCtx *)
{
    char path[240];
    if (g_memo_state != MEMO_RUN) {
        return "Off";
    }
    int p = 0;
    str_add(g_memo, sizeof g_memo, &p, g_memo_dirty ? "Changed, not saved yet" : (memo_path(path, sizeof path) ? "In exelmemoire.mem" : "No core folder: not saved"));
    return g_memo;
}

// The table of the C64 keys (T353 S6): the text is generated from the same table as the gateware's (tools/gen_keymaps.py), shown in the base's message box
const char key_table_text[] =
#include "keytable.inc"
;
int keytable(CoreCtx *, const OpArgs &, OpOut &o)
{
    if (!g_api->dlg || !g_api->dlg->message) {
        return fail(o, "No dialog service");
    }
    g_api->dlg->message("C64 keys on the EXL 100", key_table_text);
    return OPE_OK;
}

const char *frames(CoreCtx *)
{
    int p = 0;
    str_num(g_frames, sizeof g_frames, &p, g_api && g_api->io ? rd32(DRV_machine_frames_ADDR) : 0, 1);
    return g_frames;
}

const ArgSpec rom_arg[] = { ARG_BLOB("data") };
const ArgSpec path_arg[] = { ARG_PATH("path") };
const LibOpDecl ops[] = {
    { "exelvision.save", nullptr, 0, save },
    { "exelvision.put_7020", rom_arg, 1, put_7020 },
    { "exelvision.put_7041", rom_arg, 1, put_7041 },
    { "exelvision.put_cros", rom_arg, 1, put_cros },
    { "exelvision.put_exeldisk", rom_arg, 1, put_exeldisk },
    { "exelvision.cart_load", path_arg, 1, cart_load },
    { "exelvision.cart_eject", nullptr, 0, cart_eject },
    { "exelvision.tape_load", path_arg, 1, tape_load },
    { "exelvision.tape_eject", nullptr, 0, tape_eject },
    { "exelvision.tape_play", nullptr, 0, tape_play },
    { "exelvision.tape_rewind", nullptr, 0, tape_rewind },
    { "exelvision.poll", nullptr, 0, poll },
    { "exelvision.keytable", nullptr, 0, keytable },
};
const LibStateDecl states[] = { { "exelvision.frames", frames }, { "exelvision.cart", cart_state }, { "exelvision.tape", tape_state }, { "exelvision.memo", memo_state } };

// ---- the core hooks (core_hooks.h; their meaning is MultiCore's coreapp/src/desc.h, CoreDesc::init and release)
// init holds the machine, release lets it go. The base's Reset (the task "Reset", machine.cold_reset) is init, the reset-time settings, reset_ms of
// desc.toml, release. Restart Core (machine.restart) is the cold_start hook when a core has one (this one has none), then init, the ROMs, every
// setting, reset_ms, release (MultiCore coreapp/src/boot.cc, boot_restart and reload). A start is init, every setting, release, then start. With
// hooks that do nothing neither entry resets the machine (audit A34). The hold is CTRL b0, which holds the machine in
// reset (layer2_exelvision.v m_rst); the other bits of CTRL stay as they are.
int ctrl_hold(bool on, char *msg, int msglen)
{
    if (!g_api->io) {
        int p = 0;
        str_add(msg, msglen, &p, "No register window");
        return 1;
    }
    const uint32_t r = reg(DRV_machine_ctrl_ADDR);
    const uint8_t v = g_api->io->rd(r);
    g_api->io->wr(r, on ? (uint8_t)(v | 1u) : (uint8_t)(v & ~1u));
    return 0;
}
int hook_init(char *msg, int msglen) { return ctrl_hold(true, msg, msglen); }
int hook_release(char *msg, int msglen) { return ctrl_hold(false, msg, msglen); }

// start runs once, after the groups of the api exist and after the base applied every setting at the start (MultiCore coreapp/src/boot.cc, run.cc hooks_start). The
// machine is a PAL one (50 Hz, the TMS3556 has no 525-line mode): the host's outputs run the 50 Hz row whatever System Mode the person left behind. board->video_set_system
// and nothing else of the host (no io->video_format: that moves sys_clk, the HDMI synthesizer's reference; core-example #8).
int hook_start(char *, int)
{
    if (g_api->board) {
        g_api->board->video_set_system(0);
    }
    return 0;
}

// The table reaches the member start (`size` and the size of the export end before menu_closed): the base calls init, release and start and no
// member after them.
const CoreHooks hooks = { offsetof(CoreHooks, menu_closed), hook_init, hook_release, 0, 0, 0, 0, hook_start };
const LibExportDecl exports[] = { { "corehooks", 1, &hooks, (uint32_t)offsetof(CoreHooks, menu_closed) } };

}  // namespace

// A seam for the host test (test_exelvision.cc), which has no dump to feed the check: replaces the SHA-1 a ROM must have (0 the 7020, 1 the 7041). Nothing else calls it.
extern "C" void exelvision_rom_expect(int which, const char *sha1_hex)
{
    if (which == 0 || which == 1) {
        rom_sha1[which] = sha1_hex;
    }
}

// A seam for the host test: the negative control of the Exelmemoire's persistence (a build that does not write the file must fail the check).
extern "C" void exelvision_memo_break(int on) { g_memo_break = on != 0; }

extern "C" int exelvision_register(const LibApi *api, LibRecord *out)
{
    if (api->abi_major != U2A_ABI_MAJOR) {
        return 1;
    }
    g_api = api;
    out->ops = ops;
    out->nops = 13;
    out->states = states;
    out->nstates = 4;
    out->export_list = exports;
    out->nexport_list = 1;
    return 0;
}
