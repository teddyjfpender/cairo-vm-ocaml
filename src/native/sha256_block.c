/* Single SHA-256 compression with the Cairo caller's arbitrary input state. */
#include <caml/mlvalues.h>
#include <stdint.h>
#include <string.h>
#ifdef OXC_HAVE_OPENSSL
#define OPENSSL_SUPPRESS_DEPRECATED
#include <openssl/sha.h>
#endif

/* Arm SHA2 instructions take four rounds at a time. This path is only
 * compiled when the target guarantees the SHA2 extension. */
#if !defined(OXC_HAVE_OPENSSL) && defined(__ARM_FEATURE_SHA2) && defined(__aarch64__)
#define OXC_ARM_SHA2
#include <arm_neon.h>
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
static void compress_bytes(uint32_t state[8], const unsigned char block[64]) {
    uint32_t words[16];
    for (int i = 0; i < 16; ++i) {
        const unsigned char *p = block + 4*i;
        words[i] = (uint32_t)p[0]<<24 | (uint32_t)p[1]<<16 | (uint32_t)p[2]<<8 | p[3];
    }
    compress_words(state, words);
}
#endif

value cvm_sha256_available(value unit) {
    (void)unit;
#if defined(OXC_HAVE_OPENSSL) || defined(OXC_ARM_SHA2)
    return Val_true;
#else
    return Val_false;
#endif
}

value cvm_sha256_block(value state, value words, value out) {
#ifdef OXC_HAVE_OPENSSL
    if (Wosize_val(state) != 8 || Wosize_val(words) != 16 || Wosize_val(out) != 8)
        return Val_false;
    SHA256_CTX ctx = {0};
    unsigned char block[64];
    for (int i = 0; i < 8; ++i) {
        uintnat w = Long_val(Field(state, i));
        if (w > UINT32_MAX) return Val_false;
        ctx.h[i] = (uint32_t)w;
    }
    for (int i = 0; i < 16; ++i) {
        uintnat w = Long_val(Field(words, i));
        if (w > UINT32_MAX) return Val_false;
        block[4*i] = w >> 24;
        block[4*i+1] = w >> 16;
        block[4*i+2] = w >> 8;
        block[4*i+3] = w;
    }
    SHA256_Transform(&ctx, block);
    for (int i = 0; i < 8; ++i) Field(out, i) = Val_long(ctx.h[i]);
    return Val_true;
#elif defined(OXC_ARM_SHA2)
    if (Wosize_val(state) != 8 || Wosize_val(words) != 16 || Wosize_val(out) != 8)
        return Val_false;
    uint32_t hash[8], block[16];
    for (int i = 0; i < 8; ++i) {
        uintnat word = Long_val(Field(state, i));
        if (word > UINT32_MAX) return Val_false;
        hash[i] = (uint32_t)word;
    }
    for (int i = 0; i < 16; ++i) {
        uintnat word = Long_val(Field(words, i));
        if (word > UINT32_MAX) return Val_false;
        block[i] = (uint32_t)word;
    }
    compress_words(hash, block);
    for (int i = 0; i < 8; ++i) Field(out, i) = Val_long(hash[i]);
    return Val_true;
#else
    (void)state; (void)words; (void)out;
    return Val_false;
#endif
}

/* Fixed SHA2-128s WOTS+ chain. Each round starts at the same public-seed
 * midstate and hashes the compressed address followed by the previous node. */
value cvm_slh_sha2_chain(value state, value address, value node, value start, value out) {
#if defined(OXC_HAVE_OPENSSL) || defined(OXC_ARM_SHA2)
    intnat first = Long_val(start);
    if (Wosize_val(state) != 8 || caml_string_length(address) != 22 ||
        caml_string_length(node) != 16 || caml_string_length(out) != 16 ||
        first < 0 || first > 15) return Val_false;
#ifdef OXC_HAVE_OPENSSL
    SHA256_CTX seed = {0};
#else
    uint32_t seed_words[8];
#endif
    unsigned char block[64] = {0};
    for (int i = 0; i < 8; ++i) {
        uintnat w = Long_val(Field(state, i));
        if (w > UINT32_MAX) return Val_false;
#ifdef OXC_HAVE_OPENSSL
        seed.h[i] = (uint32_t)w;
#else
        seed_words[i] = (uint32_t)w;
#endif
    }
    memcpy(block, String_val(address), 22);
    memcpy(block + 22, String_val(node), 16);
    block[38] = 0x80;
    /* (64 + 22 + 16) * 8 = 816 bits. */
    block[62] = 3;
    block[63] = 48;
    for (intnat round = first; round < 15; ++round) {
        block[18] = block[19] = block[20] = 0;
        block[21] = (unsigned char)round;
#ifdef OXC_HAVE_OPENSSL
        SHA256_CTX ctx = seed;
        SHA256_Transform(&ctx, block);
        for (int i = 0; i < 16; ++i)
            block[22+i] = (unsigned char)(ctx.h[i/4] >> (24-8*(i%4)));
#else
        uint32_t digest[8];
        memcpy(digest, seed_words, sizeof(digest));
        compress_bytes(digest, block);
        for (int i = 0; i < 16; ++i)
            block[22+i] = (unsigned char)(digest[i/4] >> (24-8*(i%4)));
#endif
    }
    memcpy(Bytes_val(out), block + 22, 16);
    return Val_true;
#else
    (void)state; (void)address; (void)node; (void)start; (void)out;
    return Val_false;
#endif
}

/* SHA2-128s truncated tweakable hash from an already compressed public seed.
 * SHA256_Update/Final also handle the longer WOTS+ and FORS root lists. */
value cvm_slh_sha2_thash(value state, value body, value out) {
#ifdef OXC_HAVE_OPENSSL
    if (Wosize_val(state) != 8 || caml_string_length(out) != 16) return Val_false;
    SHA256_CTX ctx;
    SHA256_Init(&ctx);
    for (int i = 0; i < 8; ++i) {
        uintnat w = Long_val(Field(state, i));
        if (w > UINT32_MAX) return Val_false;
        ctx.h[i] = (uint32_t)w;
    }
    ctx.Nl = 512;
    unsigned char digest[SHA256_DIGEST_LENGTH];
    SHA256_Update(&ctx, String_val(body), caml_string_length(body));
    SHA256_Final(digest, &ctx);
    memcpy(Bytes_val(out), digest, 16);
    return Val_true;
#elif defined(OXC_ARM_SHA2)
    if (Wosize_val(state) != 8 || caml_string_length(out) != 16) return Val_false;
    uint32_t hash[8];
    for (int i = 0; i < 8; ++i) {
        uintnat word = Long_val(Field(state, i));
        if (word > UINT32_MAX) return Val_false;
        hash[i] = (uint32_t)word;
    }
    const unsigned char *input = (const unsigned char *)String_val(body);
    size_t length = caml_string_length(body);
    size_t remaining = length;
    while (remaining >= 64) {
        compress_bytes(hash, input);
        input += 64;
        remaining -= 64;
    }
    unsigned char tail[128] = {0};
    memcpy(tail, input, remaining);
    tail[remaining] = 0x80;
    size_t padded = remaining < 56 ? 64 : 128;
    uint64_t bits = ((uint64_t)length + 64) * 8;
    for (int i = 0; i < 8; ++i)
        tail[padded-1-i] = (unsigned char)(bits >> (8*i));
    compress_bytes(hash, tail);
    if (padded == 128) compress_bytes(hash, tail + 64);
    for (int i = 0; i < 16; ++i)
        Bytes_val(out)[i] = (unsigned char)(hash[i/4] >> (24-8*(i%4)));
    return Val_true;
#else
    (void)state; (void)body; (void)out;
    return Val_false;
#endif
}
