// SPDX-License-Identifier: GPL-3.0-or-later
// The decode of the recorder's symbols against the file that the player played (T353 S9: save, then load, byte for byte).
// usage: test_k7dec <played.k7> <rec_out.bin> <rec_out.cnt>
#include <stdio.h>
#include <stdlib.h>
#include <vector>
#include "../../app/lib/k7dec.h"

static std::vector<uint8_t> slurp(const char *p)
{
    std::vector<uint8_t> v;
    FILE *f = fopen(p, "rb");
    if (!f) { fprintf(stderr, "cannot open %s\n", p); exit(2); }
    int c;
    while ((c = fgetc(f)) != EOF) v.push_back((uint8_t)c);
    fclose(f);
    return v;
}

int main(int argc, char **argv)
{
    if (argc < 4) return 2;
    const std::vector<uint8_t> want = slurp(argv[1]), win = slurp(argv[2]);
    unsigned n = 0;
    FILE *f = fopen(argv[3], "r");
    if (!f || fscanf(f, "%u", &n) != 1) return 2;
    fclose(f);
    std::vector<uint8_t> got(want.size() + 64);
    k7dec::Decoder d;
    d.init(got.data(), (uint32_t)got.size());
    for (unsigned i = 0; i < n; i++) d.feed(k7dec::sym(win.data(), i));
    d.feed(3);
    const uint32_t nb = d.n;
    const bool full = d.full;
    int bad = 0;
    if (nb != want.size() || full) { printf("FAIL length: decoded %u bytes, played %zu\n", nb, want.size()); bad = 1; }
    for (size_t i = 0; i < want.size() && i < nb; i++) {
        if (got[i] != want[i]) { printf("FAIL byte %zu: %02x, played %02x\n", i, got[i], want[i]); bad = 1; break; }
    }
    if (!bad) printf("PASS the decoded .k7 is the played one: %zu bytes, %u symbols\n", want.size(), n);
    return bad;
}
