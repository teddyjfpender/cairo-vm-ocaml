/* Experimental multi-chain ARM SHA2 kernel. Inputs are padded WOTS blocks
 * in big-endian word order, with each lane's address and initial node set. */
#include "../../src/native/arm_sha256.h"

#ifndef WOTS_LANES
#define WOTS_LANES 8
#endif

#if WOTS_LANES < 1 || WOTS_LANES > 8
#error "WOTS_LANES must be between one and eight"
#endif

unsigned arm_chain_width(void) { return WOTS_LANES; }

void arm_chain_batch(const uint32_t seed[8], uint32_t blocks[WOTS_LANES][16],
                     const unsigned char digits[WOTS_LANES]) {
    unsigned first = 15;
    for (unsigned lane = 0; lane < WOTS_LANES; ++lane)
        if (digits[lane] < first) first = digits[lane];
    for (unsigned step = first; step < 15; ++step) {
        uint32x4_t hi[WOTS_LANES], lo[WOTS_LANES], schedule[WOTS_LANES][4];
        for (unsigned lane = 0; lane < WOTS_LANES; ++lane) {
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
            for (unsigned lane = 0; lane < WOTS_LANES; ++lane) {
                uint32x4_t *w = schedule[lane];
                uint32x4_t wk = vaddq_u32(w[i], k), old = hi[lane];
                hi[lane] = vsha256hq_u32(old, lo[lane], wk);
                lo[lane] = vsha256h2q_u32(lo[lane], old, wk);
                if (group < 12)
                    w[i] = vsha256su1q_u32(vsha256su0q_u32(w[i], w[(i+1)&3]),
                                            w[(i+2)&3], w[(i+3)&3]);
            }
        }
        for (unsigned lane = 0; lane < WOTS_LANES; ++lane) {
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

/* Benchmark one complete layer from preformatted blocks in signature order. */
void arm_chain_layer(const uint32_t seed[8], uint32_t blocks[35][16],
                     const unsigned char digits[35], int batch) {
    if (!batch) {
        for (unsigned chain = 0; chain < 35; ++chain) {
            uint32_t *block = blocks[chain];
            for (unsigned step = digits[chain]; step < 15; ++step) {
                uint32_t digest[8];
                __builtin_memcpy(digest, seed, sizeof digest);
                block[4] &= 0xffff0000;
                block[5] = (block[5] & 0xffff) | (step << 16);
                compress_words(digest, block);
                block[5] = (block[5] & 0xffff0000) | (digest[0] >> 16);
                for (unsigned i = 1; i < 4; ++i)
                    block[5+i] = (digest[i-1] << 16) | (digest[i] >> 16);
                block[9] = (digest[3] << 16) | (block[9] & 0xffff);
            }
        }
        return;
    }

    unsigned counts[16] = {0}, order[35];
    for (unsigned i = 0; i < 35; ++i) ++counts[digits[i]];
    unsigned offset = 0;
    for (unsigned i = 0; i < 16; ++i) {
        unsigned count = counts[i];
        counts[i] = offset;
        offset += count;
    }
    for (unsigned i = 0; i < 35; ++i) order[counts[digits[i]]++] = i;

    for (unsigned first = 0; first < 35; first += WOTS_LANES) {
        uint32_t lanes[WOTS_LANES][16] = {0};
        unsigned char starts[WOTS_LANES];
        for (unsigned i = 0; i < WOTS_LANES; ++i) {
            starts[i] = 15;
            if (first+i < 35) {
                unsigned chain = order[first+i];
                starts[i] = digits[chain];
                __builtin_memcpy(lanes[i], blocks[chain], sizeof lanes[i]);
            }
        }
        arm_chain_batch(seed, lanes, starts);
        for (unsigned i = 0; i < WOTS_LANES && first+i < 35; ++i)
            __builtin_memcpy(blocks[order[first+i]], lanes[i], sizeof lanes[i]);
    }
}

/* Caller supplies the first 14 address bytes (layer, tree, type, keypair)
 * and one signature layer. Return endpoints in the original chain order. */
int arm_wots_endpoints(const uint32_t seed[8], const unsigned char prefix[14],
                       const unsigned char signature[560], const unsigned char digits[35],
                       unsigned char endpoints[560], int batch) {
    uint32_t blocks[35][16];
    for (unsigned i = 0; i < 35; ++i) {
        if (digits[i] > 15) return 0;
        unsigned char block[64] = {0};
        __builtin_memcpy(block, prefix, 14);
        block[17] = i;
        __builtin_memcpy(block + 22, signature + 16*i, 16);
        block[38] = 0x80;
        block[62] = 3;
        block[63] = 48;
        for (unsigned j = 0; j < 16; ++j) {
            const unsigned char *p = block + 4*j;
            blocks[i][j] = (uint32_t)p[0]<<24 | (uint32_t)p[1]<<16 | (uint32_t)p[2]<<8 | p[3];
        }
    }
    arm_chain_layer(seed, blocks, digits, batch);
    for (unsigned i = 0; i < 35; ++i)
        for (unsigned j = 0; j < 16; ++j) {
            unsigned offset = 22+j;
            endpoints[16*i+j] = blocks[i][offset/4] >> (24-8*(offset%4));
        }
    return 1;
}

void arm_wots_seed(const unsigned char seed[16], uint32_t state[8]) {
    const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                            0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    uint32_t block[16] = {0};
    for (unsigned i = 0; i < 16; ++i)
        block[i/4] |= (uint32_t)seed[i] << (24-8*(i%4));
    __builtin_memcpy(state, iv, sizeof iv);
    compress_words(state, block);
}
