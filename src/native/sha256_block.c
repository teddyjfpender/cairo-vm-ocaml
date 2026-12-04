/* Single SHA-256 compression with the Cairo caller's arbitrary input state. */
#include <caml/mlvalues.h>
#include <stdint.h>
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
