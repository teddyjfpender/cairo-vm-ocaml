/* Unkeyed 32-byte digests over the supplied bytes. The Cairo profile owns
   validation of the source span and recording the input/output relation. */
#include "pq_hash_kernels.h"
#include "field.h"
#include <caml/mlvalues.h>
#include <caml/bigarray.h>
#include <stddef.h>
#include <string.h>

static const uint32_t iv[8] = {
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
};

static void block_words(const uint8_t *bytes, size_t n, uint32_t words[16]) {
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
  /* memcpy accepts unaligned input and has no strict-aliasing requirements. */
  if (n < 64) memset(words, 0, 64);
  memcpy(words, bytes, n);
#else
  memset(words, 0, 64);
  for (size_t i = 0; i < n; ++i)
    words[i / 4] |= (uint32_t)bytes[i] << (8 * (i % 4));
#endif
}

static void blake2s(const uint8_t *data, size_t len, uint32_t out[8]) {
  uint32_t words[16];
  uint64_t count = 0;
  memcpy(out, iv, 32);
  out[0] ^= 0x01010020; /* digest length 32, key length 0, fanout/depth 1 */
  while (len > 64) {
    block_words(data, 64, words);
    count += 64;
    cvm_blake2s_compress_words(out, words, (uint32_t)count, count >> 32, 0, 0);
    data += 64;
    len -= 64;
  }
  block_words(data, len, words);
  count += len;
  cvm_blake2s_compress_words(out, words, (uint32_t)count, count >> 32, UINT32_MAX, 0);
}

enum { CHUNK_START = 1, CHUNK_END = 2, PARENT = 4, ROOT = 8 };

static void chunk(const uint8_t *data, size_t len, uint64_t index, uint32_t root, uint32_t out[8]) {
  uint32_t cv[8], words[16], compressed[16];
  uint32_t ctl[4] = {(uint32_t)index, index >> 32, 64, CHUNK_START};
  memcpy(cv, iv, 32);
  while (len > 64) {
    block_words(data, 64, words);
    cvm_blake3_compress_words(cv, words, ctl, compressed);
    memcpy(cv, compressed, 32);
    data += 64;
    len -= 64;
    ctl[3] = 0;
  }
  block_words(data, len, words);
  ctl[2] = (uint32_t)len;
  ctl[3] |= CHUNK_END | root;
  cvm_blake3_compress_words(cv, words, ctl, compressed);
  memcpy(out, compressed, 32);
}

#if defined(__aarch64__) && defined(__GNUC__) && !defined(CVM_DISABLE_FOUR_CHUNKS) && defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
#define CVM_FOUR_CHUNKS 1
#include "pq_blake3_schedule.h"

/* Lanes are four independent chunk indices. Parent CVs and ROOT stay in
   the ordinary tree evaluator; this path consumes exactly four full chunks. */
typedef uint32_t four_words __attribute__((vector_size(16)));

static inline four_words rotate_lanes(four_words x, unsigned amount) {
  return (x >> amount) | (x << (32 - amount));
}
static inline void mix_lanes(four_words *a, four_words *b, four_words *c, four_words *d,
                             four_words x, four_words y) {
  *a += *b + x; *d = rotate_lanes(*d ^ *a, 16);
  *c += *d;     *b = rotate_lanes(*b ^ *c, 12);
  *a += *b + y; *d = rotate_lanes(*d ^ *a, 8);
  *c += *d;     *b = rotate_lanes(*b ^ *c, 7);
}
static void chunk_cvs4(const uint8_t *bytes, uint64_t first, uint32_t out[32]) {
  four_words cv[8], lo, hi;
  for (unsigned j = 0; j < 8; ++j) cv[j] = (four_words){iv[j], iv[j], iv[j], iv[j]};
  for (unsigned lane = 0; lane < 4; ++lane) {
    lo[lane] = (uint32_t)(first + lane);
    hi[lane] = (uint32_t)((first + lane) >> 32);
  }
  for (unsigned block = 0; block < 16; ++block) {
    four_words v[16], m[16];
    uint32_t raw[4][16];
    for (unsigned lane = 0; lane < 4; ++lane)
      memcpy(raw[lane], bytes + lane * 1024 + block * 64, 64);
    for (unsigned j = 0; j < 16; ++j)
      m[j] = (four_words){raw[0][j],raw[1][j],raw[2][j],raw[3][j]};
    memcpy(v, cv, sizeof(cv));
    for (unsigned j = 0; j < 4; ++j)
      v[8+j] = (four_words){iv[j],iv[j],iv[j],iv[j]};
    v[12] = lo; v[13] = hi; v[14] = (four_words){64,64,64,64};
    uint32_t flags = block == 0 ? CHUNK_START : (block == 15 ? CHUNK_END : 0);
    v[15] = (four_words){flags,flags,flags,flags};
    for (unsigned round = 0; round < 7; ++round) {
      const unsigned *p = blake3_schedule[round];
#define FOUR(a,b,c,d,j) mix_lanes(&v[a],&v[b],&v[c],&v[d],m[p[j]],m[p[(j)+1]])
      FOUR(0,4,8,12,0); FOUR(1,5,9,13,2); FOUR(2,6,10,14,4); FOUR(3,7,11,15,6);
      FOUR(0,5,10,15,8); FOUR(1,6,11,12,10); FOUR(2,7,8,13,12); FOUR(3,4,9,14,14);
#undef FOUR
    }
    for (unsigned j = 0; j < 8; ++j) cv[j] = v[j] ^ v[8+j];
  }
  for (unsigned lane = 0; lane < 4; ++lane)
    for (unsigned j = 0; j < 8; ++j) out[lane*8+j] = cv[j][lane];
}
#endif

/* Split at the largest power of two in chunks strictly below the chunk
   count. Recursion depth is bounded by the number of bits in size_t. */
static void blake3(const uint8_t *data, size_t len, uint64_t index, uint32_t root, uint32_t out[8]) {
  if (len <= 1024) {
    chunk(data, len, index, root, out);
    return;
  }
  size_t split = 1024;
  while (split <= (len - 1) / 2) split *= 2;
  uint32_t children[16], compressed[16], ctl[] = {0, 0, 64, PARENT | root};
#ifdef CVM_FOUR_CHUNKS
  if (len == 4096) {
    uint32_t cvs[32], child[16];
    const uint32_t parent[] = {0, 0, 64, PARENT};
    chunk_cvs4(data, index, cvs);
    for (unsigned side = 0; side < 2; ++side) {
      cvm_blake3_compress_words(iv, cvs + 16*side, parent, child);
      memcpy(children + 8*side, child, 32);
    }
  } else
#endif
  {
    blake3(data, split, index, 0, children);
    blake3(data + split, len - split, index + split / 1024, 0, children + 8);
  }
  cvm_blake3_compress_words(iv, children, ctl, compressed);
  memcpy(out, compressed, 32);
}

CAMLprim value cvm_pq_byte_digest(value use_blake3, value input, value output) {
  uint32_t digest[8];
  const uint8_t *data = (const uint8_t *)Bytes_val(input);
  size_t len = caml_string_length(input);
  if (Bool_val(use_blake3)) blake3(data, len, 0, ROOT, digest);
  else blake2s(data, len, digest);
  for (unsigned i = 0; i < 32; ++i)
    Bytes_val(output)[i] = (uint8_t)(digest[i / 4] >> (8 * (i % 4)));
  return Val_unit;
}

/* A canonical byte has the VM cell encoding (byte << 2) | 1.
   Keep relative offsets so the caller can name the first invalid Cairo cell. */
CAMLprim value cvm_pq_copy_span(value seg, value offset, value size, value dest, value start) {
  intnat off = Long_val(offset), len = Long_val(size), dst = Long_val(start);
  intnat capacity = Caml_ba_array_val(seg)->dim[0];
  intnat output_len = caml_string_length(dest);
  if (off < 0 || dst < 0 || len < 0 || len > capacity - off || len > output_len - dst)
    return Val_long(-2);
  const uintnat *cells = Caml_ba_data_val(seg);
  intnat i = 0;
  /* Validate eight encodings before copying them. A failing group resumes
     the exact scalar check so diagnostics still name the first bad cell. */
  for (; len - i >= 8; i += 8) {
    uintnat invalid = 0;
    for (unsigned j = 0; j < 8; ++j) invalid |= cells[off + i + j] ^ 1;
    if (invalid & ~(uintnat)0x3fc) break;
    for (unsigned j = 0; j < 8; ++j)
      Bytes_val(dest)[dst + i + j] = (uint8_t)(cells[off + i + j] >> 2);
  }
  for (; i < len; ++i) {
    uintnat cell = cells[off + i];
    if ((cell & ~(uintnat)0x3fc) != 1) return Val_long(i);
    Bytes_val(dest)[dst + i] = (uint8_t)(cell >> 2);
  }
  return Val_long(-1);
}

/* Decode one 104-byte SHA3-384 rate into four u200s and a u32. All byte
   encodings are checked before writing a field slot or publishing a result. */
CAMLprim value cvm_pq_pack_rate(value segment, value offset, value pool, value first, value outputs) {
  intnat off = Long_val(offset), slot = Long_val(first);
  intnat capacity = Caml_ba_array_val(segment)->dim[0];
  intnat pool_slots = Caml_ba_array_val(pool)->dim[0] / 32;
  if (off < 0 || off > capacity - 104 || slot < 0 || slot > pool_slots - 5 || Wosize_val(outputs) != 5)
    return Val_long(-2);
  const uintnat *cells = (const uintnat *)Caml_ba_data_val(segment) + off;
  uint8_t bytes[104];
  for (int i = 0; i < 104; ++i) {
    if ((cells[i] & ~(uintnat)0x3fc) != 1) return Val_long(i);
    bytes[i] = (uint8_t)(cells[i] >> 2);
  }
  for (int i = 0; i < 5; ++i) {
    uint64_t limbs[4] = {0};
    int n = i == 4 ? 4 : 25;
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
    memcpy(limbs, bytes + i*25, n);
#else
    for (int j = 0; j < n; ++j)
      limbs[j/8] |= (uint64_t)bytes[i*25+j] << (8*(j%8));
#endif
    intnat code = store(pool, limbs, slot);
    if ((code & 3) == 3) ++slot;
    Field(outputs, i) = Val_long(code);
  }
  return Val_long(-1);
}

/* FIPS 202 SHA3-384. Preserve the Keccak-f permutation already used by the
   ordinary Cairo builtin. At rate boundaries the suffix occupies a new block. */
extern void keccak_f1600_raw(uint64_t lanes[25]);

static void absorb_sha3_rate(uint64_t state[25], const uint8_t block[104]) {
  for (unsigned i = 0; i < 13; ++i) {
    uint64_t lane = 0;
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
    memcpy(&lane, block + 8*i, 8);
#else
    for (unsigned j = 0; j < 8; ++j) lane |= (uint64_t)block[8*i+j] << (8*j);
#endif
    state[i] ^= lane;
  }
  keccak_f1600_raw(state);
}

CAMLprim value cvm_pq_sha3_384(value input, value output) {
  uint64_t state[25] = {0};
  const uint8_t *data = Bytes_val(input);
  size_t remaining = caml_string_length(input);
  while (remaining >= 104) {
    absorb_sha3_rate(state, data);
    remaining -= 104;
    data += 104;
  }
  uint8_t last[104] = {0};
  memcpy(last, data, remaining);
  last[remaining] = 0x06;
  last[103] |= 0x80;
  absorb_sha3_rate(state, last);
  for (unsigned i = 0; i < 48; ++i) Bytes_val(output)[i] = (uint8_t)(state[i/8] >> (8*(i%8)));
  return Val_unit;
}
