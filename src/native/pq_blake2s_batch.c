/* RFC 7693 sequential BLAKE2s-256, four messages in parallel on arm64. */
#include "pq_blake2s_batch.h"
#include "pq_hash_kernels.h"
#include <string.h>
#ifndef CVM_BATCH_STANDALONE
#include <caml/mlvalues.h>
#endif

static const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                               0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};

/* A full contiguous block is borrowed even when unaligned. At the join or
   for partial final blocks we copy only actual bytes into a local block. */
static const uint8_t *block(const struct pq_bytes_pair *m, size_t off,
                            size_t n, uint8_t scratch[64]) {
  if (off < m->left_len) {
    size_t left = m->left_len - off;
    if (n == 64 && left >= n) return m->left + off;
    size_t first = left < n ? left : n;
    memcpy(scratch, m->left + off, first);
    if (first < n) memcpy(scratch + first, m->right, n - first);
  } else {
    size_t pos = off - m->left_len;
    if (n == 64) return m->right + pos;
    if (n) memcpy(scratch, m->right + pos, n);
  }
  if (n < 64) memset(scratch + n, 0, 64 - n);
  return scratch;
}

#if defined(__aarch64__) && defined(__GNUC__) && !defined(CVM_BATCH_SCALAR) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
#define CVM_BATCH_NEON 1
typedef uint32_t lanes __attribute__((vector_size(16)));

static inline lanes rotate32(lanes v, unsigned n) { return (v >> n) | (v << (32-n)); }
static inline void mix(lanes *a, lanes *b, lanes *c, lanes *d, lanes x, lanes y) {
  *a += *b + x; *d = rotate32(*d ^ *a, 16); *c += *d; *b = rotate32(*b ^ *c, 12);
  *a += *b + y; *d = rotate32(*d ^ *a, 8); *c += *d; *b = rotate32(*b ^ *c, 7);
}

static void nonfinal_blocks(const struct pq_bytes_pair messages[4], size_t end, uint32_t h[4][8]) {
  lanes state[8];
  for (unsigned j = 0; j < 8; ++j) state[j] = (lanes){h[0][j],h[1][j],h[2][j],h[3][j]};
  for (size_t off = 0; off < end; off += 64) {
    lanes v[16], w[16];
    uint32_t raw[4][16];
    uint8_t tmp[4][64];
    for (unsigned l = 0; l < 4; ++l) memcpy(raw[l], block(&messages[l], off, 64, tmp[l]), 64);
    for (unsigned j = 0; j < 16; ++j) w[j] = (lanes){raw[0][j],raw[1][j],raw[2][j],raw[3][j]};
    memcpy(v, state, sizeof(state));
    for (unsigned j = 0; j < 8; ++j) v[8+j] = (lanes){iv[j],iv[j],iv[j],iv[j]};
    uint64_t count = (uint64_t)off + 64;
    v[12] ^= (uint32_t)count;
    v[13] ^= (uint32_t)(count >> 32);
#define ROUND(a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p) do { \
    mix(v+0,v+4,v+8,v+12,w[a],w[b]); mix(v+1,v+5,v+9,v+13,w[c],w[d]); \
    mix(v+2,v+6,v+10,v+14,w[e],w[f]); mix(v+3,v+7,v+11,v+15,w[g],w[h]); \
    mix(v+0,v+5,v+10,v+15,w[i],w[j]); mix(v+1,v+6,v+11,v+12,w[k],w[l]); \
    mix(v+2,v+7,v+8,v+13,w[m],w[n]); mix(v+3,v+4,v+9,v+14,w[o],w[p]); \
  } while (0)
#include "pq_blake2s_rounds.h"
#undef ROUND
    for (unsigned j = 0; j < 8; ++j) state[j] ^= v[j] ^ v[j+8];
  }
  for (unsigned l = 0; l < 4; ++l)
    for (unsigned j = 0; j < 8; ++j) h[l][j] = state[j][l];
}
#endif

int cvm_pq_blake2s_batch(const struct pq_bytes_pair messages[4], uint8_t out[4][32]) {
  size_t size[4], shared = 0;
  uint32_t h[4][8];
  for (unsigned l = 0; l < 4; ++l) {
    if (messages[l].right_len > SIZE_MAX - messages[l].left_len) return 0;
    size[l] = messages[l].left_len + messages[l].right_len;
    memcpy(h[l], iv, 32);
    h[l][0] ^= 0x01010020;
  }
#ifdef CVM_BATCH_NEON
  size_t shortest = size[0];
  for (unsigned l = 1; l < 4; ++l) if (size[l] < shortest) shortest = size[l];
  /* Never absorb a lane's last block here, even when its length is 64. */
  shared = shortest ? ((shortest-1)/64)*64 : 0;
  if (shared) nonfinal_blocks(messages, shared, h);
#endif
  for (unsigned l = 0; l < 4; ++l) {
    size_t off = shared;
    do {
      size_t n = size[l]-off > 64 ? 64 : size[l]-off;
      uint8_t tmp[64];
      const uint8_t *raw = block(&messages[l], off, n, tmp);
      uint32_t w[16];
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
      memcpy(w, raw, 64);
#else
      for (unsigned j = 0; j < 16; ++j) w[j] = (uint32_t)raw[4*j] |
        (uint32_t)raw[4*j+1]<<8 | (uint32_t)raw[4*j+2]<<16 | (uint32_t)raw[4*j+3]<<24;
#endif
      off += n;
      cvm_blake2s_compress_words(h[l], w, (uint32_t)off, (uint32_t)((uint64_t)off>>32),
                                 off == size[l] ? UINT32_MAX : 0, 0);
    } while (off < size[l]);
    for (unsigned j = 0; j < 32; ++j) out[l][j] = h[l][j/4] >> (8*(j%4));
  }
  return 1;
}

#ifndef CVM_BATCH_STANDALONE
CAMLprim value cvm_pq_blake2s_batch_into(value pairs, value outputs) {
  struct pq_bytes_pair m[4];
  uint8_t digests[4][32];
  if (Wosize_val(pairs) != 4 || Wosize_val(outputs) != 4) return Val_false;
  for (unsigned l = 0; l < 4; ++l) {
    value p = Field(pairs,l), a = Field(p,0), b = Field(p,1);
    if (caml_string_length(Field(outputs,l)) != 32) return Val_false;
    m[l] = (struct pq_bytes_pair){Bytes_val(a),Bytes_val(b),caml_string_length(a),caml_string_length(b)};
  }
  if (!cvm_pq_blake2s_batch(m,digests)) return Val_false;
  for (unsigned l = 0; l < 4; ++l) memcpy(Bytes_val(Field(outputs,l)),digests[l],32);
  return Val_true;
}
#endif
