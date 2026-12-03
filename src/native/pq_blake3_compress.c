/* BLAKE3 scalar compression. All arithmetic is modulo 2^32. */
#include <stdint.h>
#include <caml/mlvalues.h>
#include "pq_hash_kernels.h"
#include <caml/bigarray.h>

static inline uint32_t ror32(uint32_t x, unsigned k) {
  return (x >> k) | (x << (32 - k));
}

static inline void mix(uint32_t *a, uint32_t *b, uint32_t *c, uint32_t *d,
                       uint32_t x, uint32_t y) {
  *a += *b + x; *d = ror32(*d ^ *a, 16);
  *c += *d;     *b = ror32(*b ^ *c, 12);
  *a += *b + y; *d = ror32(*d ^ *a, 8);
  *c += *d;     *b = ror32(*b ^ *c, 7);
}

static const unsigned schedule[7][16] = {
  {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
  {2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8},
  {3, 4, 10, 12, 13, 2, 7, 14, 6, 5, 9, 0, 11, 15, 8, 1},
  {10, 7, 12, 9, 14, 3, 13, 15, 4, 0, 11, 2, 5, 8, 1, 6},
  {12, 13, 9, 11, 15, 10, 14, 8, 7, 2, 5, 3, 0, 1, 6, 4},
  {9, 14, 11, 5, 8, 12, 15, 1, 13, 3, 0, 10, 2, 6, 4, 7},
  {11, 15, 5, 0, 1, 9, 8, 6, 14, 10, 2, 12, 3, 4, 7, 13},
};

void cvm_blake3_compress_words(const uint32_t cv[8], const uint32_t m[16],
                           const uint32_t control[4], uint32_t out[16]) {
  uint32_t s[16];
  for (unsigned i = 0; i < 8; ++i) s[i] = cv[i];
  s[8] = 0x6a09e667; s[9] = 0xbb67ae85; s[10] = 0x3c6ef372; s[11] = 0xa54ff53a;
  for (unsigned i = 0; i < 4; ++i) s[12+i] = control[i];
  for (unsigned i = 0; i < 7; ++i) {
    const unsigned *p = schedule[i];
#define G(a,b,c,d,j) mix(&s[a], &s[b], &s[c], &s[d], m[p[j]], m[p[(j)+1]])
    G(0,4,8,12,0); G(1,5,9,13,2); G(2,6,10,14,4); G(3,7,11,15,6);
    G(0,5,10,15,8); G(1,6,11,12,10); G(2,7,8,13,12); G(3,4,9,14,14);
#undef G
  }
  for (unsigned i = 0; i < 8; ++i) {
    out[i] = s[i] ^ s[i+8];
    out[i+8] = s[i+8] ^ cv[i];
  }
}

CAMLprim value cvm_pq_blake3(value cv, value message, value lo, value hi,
                             value length, value flags, value out) {
  uint32_t chaining[8], m[16], result[16];
  const uint32_t control[] = {Long_val(lo), Long_val(hi), Long_val(length), Long_val(flags)};
  for (unsigned i = 0; i < 8; ++i) chaining[i] = Long_val(Field(cv, i));
  for (unsigned i = 0; i < 16; ++i) m[i] = Long_val(Field(message, i));
  cvm_blake3_compress_words(chaining, m, control, result);
  for (unsigned i = 0; i < 16; ++i) Field(out, i) = Val_long(result[i]);
  return Val_unit;
}

CAMLprim value cvm_pq_blake3_byte(value *args, int argc) {
  (void)argc;
  return cvm_pq_blake3(args[0], args[1], args[2], args[3], args[4], args[5], args[6]);
}

/* Segment cells contain the unboxed Felt.t code. Every canonical u32 is a
   small felt; all other encodings fall back to the VM's diagnostic path.
   A failed fast path leaves outputs untouched. */
CAMLprim value cvm_pq_blake3_segment(value segment, value index, value out, value output_index) {
  intnat first = Long_val(index), capacity = Caml_ba_array_val(segment)->dim[0];
  intnat dest = Long_val(output_index);
  if (first < 0 || first > capacity - 28 || dest < 0 ||
      dest > (intnat)Wosize_val(out) - 16) return Val_false;
  const intnat *cells = (const intnat *)Caml_ba_data_val(segment) + first;
  uint32_t words[28], result[16];
  for (unsigned i = 0; i < 28; ++i) {
    uintnat code = (uintnat)cells[i];
    if ((code & 3) != 1 || (code >> 2) > UINT32_MAX) return Val_false;
    words[i] = (uint32_t)(code >> 2);
  }
  if (words[26] > 64 || words[27] > 127) return Val_false;
  cvm_blake3_compress_words(words, words + 8, words + 24, result);
  for (unsigned i = 0; i < 16; ++i)
    Field(out, dest+i) = Val_long(((uintnat)result[i] << 2) | 1);
  return Val_true;
}
