// SPDX-License-Identifier: GPL-3.0-or-later
// The decoder of the tape recorder (T353 S9): the symbols of rtl/exelvision_rec.v turned back into the bytes of a .k7 file, one symbol at a time.
// A symbol is two bits, four to a byte of the recorder's window, the first in the low bits: 0 long half period (a 0), 1 short half period (a 1), 2 gap (the block is over),
// 3 padding (the end). The ROM's write routine sends every byte MSB first, each bit as four half periods; the recorder measures the interval between two edges, so a bit is a
// group of four symbols (a majority decides; a last bit that has only its first three half periods, as the player in rtl/exl100/exl_k7.v leaves it, counts too).
// The bytes of all blocks follow each other in the file: 255 x 55, 70, the nine bytes of the header, the data, then the next block.
#pragma once
#include <stdint.h>

namespace k7dec {

struct Decoder {
    uint8_t *out;          // the bytes go here
    uint32_t max, n;       // room, bytes so far
    bool full;             // `out` was too small: the rest is lost
    uint32_t acc, nbit;    // the byte being made
    uint32_t g, ones;      // the group of half periods being counted

    void init(uint8_t *buf, uint32_t room)
    {
        out = buf; max = room; n = 0; full = false; acc = 0; nbit = 0; g = 0; ones = 0;
    }
    void put_bit(uint32_t bit)
    {
        acc = (acc << 1) | bit;
        if (++nbit == 8) {
            if (n < max) {
                out[n++] = (uint8_t)acc;
            } else {
                full = true;
            }
            acc = 0;
            nbit = 0;
        }
    }
    void end_group()       // the group stops at a gap: three half periods are a bit, one or two are not
    {
        if (g == 3) {
            put_bit(ones > 1 ? 1u : 0u);
        }
        g = 0; ones = 0;
    }
    void feed(unsigned s)
    {
        if (s >= 2) {                                // a gap or the padding: the block is over, a part of a byte is dropped
            end_group();
            acc = 0; nbit = 0;
            return;
        }
        ones += s;
        if (++g == 4) {
            put_bit(ones > 2 ? 1u : 0u);
            g = 0; ones = 0;
        }
    }
};

inline unsigned sym(const uint8_t *window, uint32_t i) { return (window[i >> 2] >> (2 * (i & 3))) & 3u; }

}  // namespace k7dec
