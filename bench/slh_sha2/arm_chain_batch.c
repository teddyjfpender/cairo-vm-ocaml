/* Experimental eight-chain ARM SHA2 kernel. Inputs are padded WOTS blocks
 * in big-endian word order, with each lane's address and initial node set. */
#include "../../src/native/arm_sha256.h"

void arm_chain_batch(const uint32_t seed[8], uint32_t blocks[8][16],
                     const unsigned char digits[8]) {
    unsigned first = 15;
    for (unsigned lane = 0; lane < 8; ++lane)
        if (digits[lane] < first) first = digits[lane];
    for (unsigned step = first; step < 15; ++step) {
        uint32x4_t hi[8], lo[8], schedule[8][4];
        for (unsigned lane = 0; lane < 8; ++lane) {
            /* The four-byte step at offset 18 crosses a word boundary. */
            blocks[lane][4] &= 0xffff0000;
            blocks[lane][5] = (blocks[lane][5] & 0xffff) | (step << 16);
            hi[lane] = vld1q_u32(seed);
            lo[lane] = vld1q_u32(seed + 4);
            for (unsigned i = 0; i < 4; ++i)
                schedule[lane][i] = vld1q_u32(blocks[lane] + 4*i);
        }
        for (unsigned group = 0; group < 16; ++group) {
            unsigned i = group & 3;
            uint32x4_t k = vld1q_u32(round_constants + 4*group);
            for (unsigned lane = 0; lane < 8; ++lane) {
                uint32x4_t *w = schedule[lane];
                uint32x4_t wk = vaddq_u32(w[i], k), old = hi[lane];
                hi[lane] = vsha256hq_u32(old, lo[lane], wk);
                lo[lane] = vsha256h2q_u32(lo[lane], old, wk);
                if (group < 12)
                    w[i] = vsha256su1q_u32(vsha256su0q_u32(w[i], w[(i+1)&3]),
                                            w[(i+2)&3], w[(i+3)&3]);
            }
        }
        for (unsigned lane = 0; lane < 8; ++lane) {
            if (step < digits[lane]) continue;
            uint32_t digest[4], *block = blocks[lane];
            vst1q_u32(digest, vaddq_u32(vld1q_u32(seed), hi[lane]));
            /* Install the 16-byte endpoint at offset 22, preserving padding. */
            block[5] = (block[5] & 0xffff0000) | (digest[0] >> 16);
            for (unsigned i = 1; i < 4; ++i)
                block[5+i] = (digest[i-1] << 16) | (digest[i] >> 16);
            block[9] = (digest[3] << 16) | (block[9] & 0xffff);
        }
    }
}
