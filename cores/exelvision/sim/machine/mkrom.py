#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Own test programs for the two TMS7000 of the machine, so that the bench needs no third-party ROM.

Writes rom20.hex (2 KB, 7020, at F800), rom41.hex (4 KB, 7041, at F000) and cart.hex (32,256 bytes, at 0200): one byte per line, last line terminated.

7041: waits for the mailbox byte of the 7020 (WX318, port C with B5 low), inverts it, puts it on port C and raises B6 (clock of WX319).
7020: sends A5 through the mailbox (0130), waits until WX319 (0130) reads 5A, stores 5A to SRAM C000 and 77 to C001, then
      programs the TMS3556 for bitmap mode (registers by the pointer protocol on 012D) and fills the VRAM with 250 lines of
      120 counter bytes and two zero tail bytes (012E), and goes on into the cartridge (BR @0200), which stores C3, the byte read at 0220 (3C)
      and D5 to SRAM C003-C005.
"""
import sys


class Asm:
    def __init__(self, base):
        self.base = base
        self.b = bytearray()
        self.lab = {}
        self.fix = []

    def pc(self):
        return self.base + len(self.b)

    def label(self, n):
        self.lab[n] = self.pc()

    def emit(self, *v):
        self.b += bytes(v)

    def rel(self, n):
        self.fix.append((len(self.b), n))
        self.b.append(0)

    def done(self):
        for at, n in self.fix:
            d = self.lab[n] - (self.base + at + 1)
            assert -128 <= d < 128, n
            self.b[at] = d & 0xFF
        return bytes(self.b)

    # instructions used (opcodes of TI's data manual, checked against sim/cpu/tms7000_ref.py)
    def mov_i_a(self, v): self.emit(0x22, v)
    def mov_i_r(self, v, r): self.emit(0x72, v, r)
    def mov_r_a(self, r): self.emit(0x12, r)
    def sta(self, a): self.emit(0x8B, a >> 8, a & 0xFF)
    def lda(self, a): self.emit(0x8A, a >> 8, a & 0xFF)
    def inc_r(self, r): self.emit(0xD3, r)
    def clr_a(self): self.emit(0xB5)
    def inv_a(self): self.emit(0xB4)
    def movp_a_p(self, p): self.emit(0x82, p)
    def movp_p_a(self, p): self.emit(0x80, p)
    def movp_i_p(self, v, p): self.emit(0xA2, v, p)
    def cmp_i_a(self, v): self.emit(0x2D, v)
    def djnz_r(self, r, lab): self.emit(0xDA, r); self.rel(lab)
    def jz(self, lab): self.emit(0xE2); self.rel(lab)
    def jnz(self, lab): self.emit(0xE6); self.rel(lab)
    def jmp(self, lab): self.emit(0xE0); self.rel(lab)


def rom41():
    a = Asm(0xF000)
    a.movp_i_p(0x9F, 0x06)            # port B: B5 = 0 (WX318 on port C), B6 = 0, B0-B4 and B7 = 1 (B2 = INT1 of the 7020 idle)
    a.label("wait")
    a.movp_p_a(0x08)                  # port C = WX318 (00 after reset)
    a.jz("wait")
    a.inv_a()
    a.movp_i_p(0xFF, 0x09)            # port C is output
    a.movp_a_p(0x08)
    a.movp_i_p(0xDF, 0x06)            # B6 = 1: rising edge, WX319 <= port C
    a.label("end")
    a.jmp("end")
    img = bytearray(b"\xff" * 4096)
    code = a.done()
    img[:len(code)] = code
    img[0xFFE - 0x0] = 0xF0           # reset vector FFFE/FFFF -> F000 (image offset 0xFFE)
    img[0xFFF] = 0x00
    return bytes(img)


def rom20():
    a = Asm(0xF800)
    a.mov_i_a(0xA5)
    a.sta(0x0130)
    a.label("w")
    a.lda(0x0130)
    a.cmp_i_a(0x5A)
    a.jnz("w")
    a.sta(0xC000)                     # 5A
    a.mov_i_a(0x77)
    a.sta(0xC001)
    # TMS3556: pointer protocol, (register, data) on 012D
    def reg(n, d):
        a.mov_i_a(n); a.sta(0x012D); a.mov_i_a(d); a.sta(0x012D)
    reg(0x01, 0xFF); reg(0x02, 0xFF)  # column/row FFFF
    reg(0x0A, 0x00)                   # BAPA = FFFF + 1 = 0
    reg(0x04, 0x00); reg(0x05, 0x00)  # CM1, CM2
    reg(0x07, 0x00)                   # CM4: margin colour 0
    reg(0x06, 0x80)                   # CM3: bitmap mode
    reg(0x01, 0x00); reg(0x02, 0x00)  # write pointer 0000
    a.mov_i_r(0, 4)                   # R4 = data counter
    a.mov_i_r(250, 2)                 # R2 = lines
    a.label("line")
    a.mov_i_r(120, 3)                 # R3 = bytes of the line
    a.label("cell")
    a.mov_r_a(4)
    a.sta(0x012E)
    a.inc_r(4)
    a.djnz_r(3, "cell")
    a.clr_a()
    a.sta(0x012E); a.sta(0x012E)      # the two tail bytes
    a.djnz_r(2, "line")
    a.mov_i_a(0x99)
    a.sta(0xC002)                     # fill done
    a.emit(0x8C, 0x02, 0x00)          # BR @0200: on into the cartridge
    img = bytearray(b"\xff" * 2048)
    code = a.done()
    img[:len(code)] = code
    img[0x7FE] = 0xF8
    img[0x7FF] = 0x00
    return bytes(img)


def cart():
    """The cartridge file starts at address 0200: code that stores C3 to SRAM C003, the byte at 0220 (3C) to C004 and D5 to C005."""
    a = Asm(0x0200)
    a.mov_i_a(0xC3)
    a.sta(0xC003)
    a.lda(0x0220)
    a.sta(0xC004)
    a.mov_i_a(0xD5)
    a.sta(0xC005)
    a.label("end")
    a.jmp("end")
    img = bytearray(b"\xff" * 32256)
    code = a.done()
    assert len(code) < 0x20
    img[:len(code)] = code
    img[0x20] = 0x3C
    return bytes(img)


def hexfile(path, data):
    with open(path, "w") as f:
        f.write("".join("%02x\n" % b for b in data))


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    hexfile(out + "/rom20.hex", rom20())
    hexfile(out + "/rom41.hex", rom41())
    hexfile(out + "/cart.hex", cart())
