/* Driver for testing the production provider under ASan/UBSan. All spans
   end exactly at the heap allocation boundary, including unaligned starts. */
#include "pq_blake2s_batch.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
  int first;
  while ((first = getchar()) != EOF) {
    if (ungetc(first, stdin) == EOF) return 1;
    struct pq_bytes_pair messages[4];
    uint8_t *owners[8], out[4][32];
    for (unsigned l = 0; l < 4; ++l) {
      const uint8_t *parts[2];
      size_t lens[2];
      for (unsigned j = 0; j < 2; ++j) {
        uint8_t h[5];
        if (fread(h,1,5,stdin) != 5) return 1;
        unsigned align = h[0];
        size_t len = (uint32_t)h[1]<<24 | (uint32_t)h[2]<<16 | (uint32_t)h[3]<<8 | h[4];
        if (align > 15 || len > 16*1024*1024) return 1;
        uint8_t *owner = malloc(align+len+((align+len)==0));
        if (!owner || fread(owner+align,1,len,stdin)!=len) return 1;
        parts[j] = owner+align; lens[j] = len; owners[2*l+j]=owner;
      }
      messages[l]=(struct pq_bytes_pair){parts[0],parts[1],lens[0],lens[1]};
    }
    if (!cvm_pq_blake2s_batch(messages,out) || fwrite(out,1,sizeof(out),stdout)!=sizeof(out)) return 1;
    for (unsigned j=0;j<8;++j) free(owners[j]);
  }
  return ferror(stdin);
}
