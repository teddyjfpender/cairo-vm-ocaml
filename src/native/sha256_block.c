/* Single SHA-256 compression with the Cairo caller's arbitrary input state. */
#include <caml/mlvalues.h>
#include <stdint.h>
#include <string.h>
#ifdef OXC_HAVE_OPENSSL
#define OPENSSL_SUPPRESS_DEPRECATED
#include <openssl/sha.h>
#endif

value cvm_sha256_available(value unit) {
    (void)unit;
#ifdef OXC_HAVE_OPENSSL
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
#else
    (void)state; (void)words; (void)out;
    return Val_false;
#endif
}

/* Fixed SHA2-128s WOTS+ chain. Each round starts at the same public-seed
 * midstate and hashes the compressed address followed by the previous node. */
value cvm_slh_sha2_chain(value state, value address, value node, value start, value out) {
#ifdef OXC_HAVE_OPENSSL
    intnat first = Long_val(start);
    if (Wosize_val(state) != 8 || caml_string_length(address) != 22 ||
        caml_string_length(node) != 16 || caml_string_length(out) != 16 ||
        first < 0 || first > 15) return Val_false;
    SHA256_CTX seed = {0};
    unsigned char block[64] = {0};
    for (int i = 0; i < 8; ++i) {
        uintnat w = Long_val(Field(state, i));
        if (w > UINT32_MAX) return Val_false;
        seed.h[i] = (uint32_t)w;
    }
    memcpy(block, String_val(address), 22);
    memcpy(block + 22, String_val(node), 16);
    block[38] = 0x80;
    /* (64 + 22 + 16) * 8 = 816 bits. */
    block[62] = 3;
    block[63] = 48;
    for (intnat round = first; round < 15; ++round) {
        SHA256_CTX ctx = seed;
        block[18] = block[19] = block[20] = 0;
        block[21] = (unsigned char)round;
        SHA256_Transform(&ctx, block);
        for (int i = 0; i < 16; ++i)
            block[22+i] = (unsigned char)(ctx.h[i/4] >> (24-8*(i%4)));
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
#else
    (void)state; (void)body; (void)out;
    return Val_false;
#endif
}
