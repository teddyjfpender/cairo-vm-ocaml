#pragma once

#include <arm_neon.h>
#include <stdint.h>

static const uint32_t round_constants[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};

static void compress_words(uint32_t state[8], const uint32_t words[16]) {
    uint32x4_t abcd = vld1q_u32(state), efgh = vld1q_u32(state + 4);
    uint32x4_t schedule[4];
    for (int i = 0; i < 4; ++i) schedule[i] = vld1q_u32(words + 4*i);
    /* Constant indices let Clang keep the rolling message schedule in registers. */
#ifdef __clang__
#pragma clang loop unroll(full)
#endif
    for (int group = 0; group < 16; ++group) {
        int i = group & 3;
        uint32x4_t wk = vaddq_u32(schedule[i], vld1q_u32(round_constants + 4*group));
        uint32x4_t previous = abcd;
        abcd = vsha256hq_u32(abcd, efgh, wk);
        efgh = vsha256h2q_u32(efgh, previous, wk);
        if (group < 12) {
            uint32x4_t partial = vsha256su0q_u32(schedule[i], schedule[(i+1)&3]);
            schedule[i] = vsha256su1q_u32(partial, schedule[(i+2)&3], schedule[(i+3)&3]);
        }
    }
    vst1q_u32(state, vaddq_u32(vld1q_u32(state), abcd));
    vst1q_u32(state + 4, vaddq_u32(vld1q_u32(state + 4), efgh));
}
