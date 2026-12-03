#ifndef OXCAIRO_PQ_HASH_KERNELS_H
#define OXCAIRO_PQ_HASH_KERNELS_H
#include <stdint.h>

void cvm_blake2s_compress_words(uint32_t state[8], const uint32_t message[16],
                                uint32_t t0, uint32_t t1, uint32_t f0, uint32_t f1);
void cvm_blake3_compress_words(const uint32_t cv[8], const uint32_t message[16],
                               const uint32_t control[4], uint32_t output[16]);
#endif
