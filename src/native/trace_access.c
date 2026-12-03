/* Process cached Stone instructions in the finalized trace. Leave an
   uncached instruction or bitmap growth to Resources.update_accessed.
   Marking is idempotent, so the fallback can repeat a partial entry. */
#include <stdint.h>
#include "trace_encoding.h"
#include "field.h"
#include <string.h>
#include <caml/mlvalues.h>
#include <caml/bigarray.h>

value cvm_contains_mark(value bytes, value start, value length) {
  intnat i = Long_val(start), n = Long_val(length);
  size_t size = caml_string_length(bytes);
  if ((uintnat)i > size || (uintnat)n > size-(uintnat)i) return Val_false;
  return Val_bool(memchr(Bytes_val(bytes)+i, 1, n) != NULL);
}

static inline int mark(value maps, value counts, intnat seg, intnat off) {
  if (seg < 0) return 0; /* Save the temporary access until its destination is known. */
  if (off < 0) return 1;
  if ((uintnat)seg >= Wosize_val(maps)) return 0;
  value map = Field(maps, seg);
  if ((uintnat)off >= caml_string_length(map)) return 0;
  unsigned char *cell = (unsigned char *)Bytes_val(map) + off;
  if (!*cell) {
    *cell = 1;
    Field(counts, seg) += 2;
  }
  return 1;
}

static inline int mark_stack(unsigned char *map, size_t length, uintnat off, intnat *new_cells) {
  if (off >= length) return 0;
  *new_cells += !map[off];
  map[off] = 1;
  return 1;
}

value cvm_trace_access(value trace, value end, value cache, value stack,
                       value maps, value counts, value state, value page) {
  const uint64_t *entries = Caml_ba_data_val(trace);
  const intnat *cells = Caml_ba_data_val(stack);
  const size_t stack_len = Caml_ba_array_val(stack)->dim[0];
  intnat cursor = Long_val(Field(state, 0)), stop = Long_val(end);
  intnat lo = Long_val(Field(state, 1)), hi = Long_val(Field(state, 2));
  if (Wosize_val(maps) < 2 || Wosize_val(counts) < 2) return Val_unit;
  value stack_map = Field(maps, 1);
  unsigned char *seen = (unsigned char *)Bytes_val(stack_map);
  size_t seen_len = caml_string_length(stack_map);
  intnat new_cells = 0, program_len = Long_val(Field(state, 5));
  while (cursor < stop) {
    uint64_t w = entries[cursor];
    intnat pc, ap, fp, code_seg = 0, width;
    value words = cache;
    intnat base_pc = 0;
    if (w & 1) {
      pc = (w >> 47) & 0xffff;
      ap = (w >> 24) & 0x7fffff;
      fp = (w >> 1) & 0x7fffff;
      width = 1;
    } else if (!(w & 2)) {
      trace_unpack_dynamic(w, &code_seg, &pc, &ap, &fp);
      width = 1;
    } else {
      if (stop-cursor < 3) break;
      code_seg = (intnat)w >> 42;
      pc = (w >> 2) & ((UINT64_C(1) << 40) - 1);
      ap = entries[cursor+1];
      fp = entries[cursor+2];
      width = 3;
    }
    if (code_seg != 0) {
      if (code_seg != Long_val(Field(state, 3))) break;
      words = page;
      base_pc = Long_val(Field(state, 4));
    }
    if ((uintnat)(pc-base_pc) >= Wosize_val(words)) break;
    uint64_t d = Long_val(Field(words, pc-base_pc));
    /* The scalar resource walker charges the eight BLAKE output cells. */
    if (!d || (d & (UINT64_C(1) << 62))) break;
    int f0 = d & 65535, f1 = (d >> 16) & 65535, f2 = (d >> 32) & 65535;
    intnat dst = ((d >> 48) & 1 ? fp : ap) + f0 - 32768;
    intnat op0 = ((d >> 49) & 1 ? fp : ap) + f1 - 32768;
    if (!mark_stack(seen, seen_len, dst, &new_cells) ||
        !mark_stack(seen, seen_len, op0, &new_cells)) break;
    intnat seg = 1, base = 0, delta = f2 - 32768;
    switch ((d >> 50) & 3) {
      case 0: {
        intnat a = (uintnat)op0 < stack_len ? cells[op0] : 0;
        if ((a & 3) != 2) { seg = -1; break; }
        seg = a >> 42;
        base = (a >> 2) & ((UINT64_C(1) << 40) - 1);
        break;
      }
      case 1: seg = code_seg; base = pc; delta = 1; break;
      case 2: base = fp; break;
      case 3: base = ap; break;
    }
    intnat address = base + delta;
    if (seg == 1) {
      if (!mark_stack(seen, seen_len, address, &new_cells)) break;
    } else if ((seg != 0 || (uintnat)address >= (uintnat)program_len) &&
               !mark(maps, counts, seg, address)) break;
    if ((code_seg != 0 || (uintnat)pc >= (uintnat)program_len) &&
        !mark(maps, counts, code_seg, pc)) break;
    if (f0 < lo) lo = f0;
    if (f1 < lo) lo = f1;
    if (f2 < lo) lo = f2;
    if (f0 > hi) hi = f0;
    if (f1 > hi) hi = f1;
    if (f2 > hi) hi = f2;
    cursor += width;
  }
  Field(counts, 1) += 2 * new_cells;
  Field(state, 0) = Val_long(cursor);
  Field(state, 1) = Val_long(lo);
  Field(state, 2) = Val_long(hi);
  return Val_unit;
}

value cvm_trace_access_byte(value *argv, int argc) {
  (void)argc;
  return cvm_trace_access(argv[0], argv[1], argv[2], argv[3], argv[4], argv[5], argv[6], argv[7]);
}

/* Cairo visits each little-endian limb from its most significant 16-bit
   part down. The 96-bit builtin takes only the first two parts of limb 1. */
value cvm_builtin_rc_limits(value pool, value segment, value size, value parts) {
  intnat n = Long_val(size), np = Long_val(parts);
  if (n <= 0 || n > Caml_ba_array_val(segment)->dim[0] || (np != 6 && np != 8))
    return Val_long(-1);
  const intnat *cells = Caml_ba_data_val(segment);
  unsigned lo = UINT16_MAX, hi = 0;
  for (intnat i = 0; i < n; ++i) {
    intnat code = cells[i];
    if (!(code & 1)) return Val_long(-1);
    u64 words[4];
    load(pool, code, words);
    for (int j = 0; j < np; ++j) {
      unsigned v = (words[j/4] >> (48-16*(j%4))) & UINT16_MAX;
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
  }
  return Val_long(((intnat)lo << 16) | hi);
}
