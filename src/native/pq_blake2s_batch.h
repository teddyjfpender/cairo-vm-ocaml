#ifndef CVM_PQ_BLAKE2S_BATCH_H
#define CVM_PQ_BLAKE2S_BATCH_H

#include <stddef.h>
#include <stdint.h>

struct pq_bytes_pair {
  const uint8_t *left, *right;
  size_t left_len, right_len;
};

/* Each pair describes one independent standard unkeyed BLAKE2s-256 message.
   Pointers must be readable for their respective lengths. */
int cvm_pq_blake2s_batch(const struct pq_bytes_pair messages[4], uint8_t out[4][32]);

#endif
