/* Unkeyed 32-byte digests over the supplied bytes. The Cairo profile owns
   validation of the source span and recording the input/output relation. */
#include "pq_hash_kernels.h"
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
  blake3(data, split, index, 0, children);
  blake3(data + split, len - split, index + split / 1024, 0, children + 8);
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
  for (intnat i = 0; i < len; ++i) {
    uintnat cell = cells[off + i];
    if ((cell & ~(uintnat)0x3fc) != 1) return Val_long(i);
    Bytes_val(dest)[dst + i] = (uint8_t)(cell >> 2);
  }
  return Val_long(-1);
}
