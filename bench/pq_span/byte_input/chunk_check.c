/* Build this harness with ASan/UBSan. Include the private evaluator so the
   four-lane and scalar chunk schedules can be compared at nonzero counters. */
#include "pq_byte_hash.c"
#include "blake3.h"
#include <stdlib.h>
#include <stdio.h>

static uint32_t next(uint32_t *state) {
  *state = *state * 1664525u + 1013904223u;
  return *state;
}

int main(void) {
  uint32_t seed = 0xd7aa917b;
  const size_t max = 262145;
  uint8_t *storage = malloc(max + 16);
  if (!storage) return 1;
  for (size_t i = 0; i < max+16; ++i) storage[i] = next(&seed) >> 24;
#ifdef CVM_FOUR_CHUNKS
  for (unsigned i = 0; i < 1024; ++i) {
    const uint8_t *start = storage + (next(&seed) % (max-4096));
    uint64_t index = (uint64_t)next(&seed) << 32;
    index |= i % 2 ? UINT32_MAX - i % 4 : next(&seed);
    uint32_t candidate[32], expected[8];
    chunk_cvs4(start, index, candidate);
    for (unsigned lane = 0; lane < 4; ++lane) {
      chunk(start + lane * 1024, 1024, index + lane, 0, expected);
      if (memcmp(candidate + 8*lane, expected, 32)) return 2;
    }
  }
#endif
  for (size_t i = 0; i < 1300; ++i) {
    size_t len = i < 48 ? ((size_t)1 << (10+i/6)) - 2 + i%6 : next(&seed) % max;
    const uint8_t *start = storage + (i % 16);
    uint32_t digest[8];
    uint8_t expected[32];
    blake3_hasher h;
    blake3_hasher_init(&h);
    blake3_hasher_update(&h, start, len);
    blake3_hasher_finalize(&h, expected, 32);
    blake3(start, len, 0, ROOT, digest);
    for (unsigned j = 0; j < 32; ++j)
      if (expected[j] != (uint8_t)(digest[j/4] >> (8*(j%4)))) return 3;
  }
  free(storage);
  puts("all chunk and message checks passed");
  return 0;
}
