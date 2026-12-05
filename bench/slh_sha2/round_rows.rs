//! Witness layout experiment for four rows of sixteen SHA-256 rounds.
//! Indices identify the original witness cells so every carried value can
//! be compared with its source before new transition constraints are written.
use p3_air::utils::pack_bits_le;
use p3_air::{Air, AirBuilder, BaseAir, WindowAccess, check_constraints};
use p3_field::{Field, PrimeCharacteristicRing};
use p3_matrix::dense::RowMajorMatrix;
use p3_sha256_air::{NUM_SHA256_COLS, Sha256Cols};
use std::borrow::Borrow;
use std::borrow::Cow;

fn projection() -> Vec<Vec<Option<usize>>> {
    let indices: Vec<_> = (0..NUM_SHA256_COLS).collect();
    let wide: &Sha256Cols<usize> = indices.as_slice().borrow();
    let mut groups = Vec::new();
    for start in [0, 16, 32, 48] {
        let end = start + 16;
        let mut row = Vec::new();
        row.extend(wide.h_in.iter().flatten().copied().map(Some));
        for chain in [&wide.a_chain, &wide.e_chain] {
            row.extend(chain[start..end + 4].iter().flatten().copied().map(Some));
        }
        // Sixteen old schedule words feed the next sixteen recurrences.
        if start == 0 {
            // Populate the otherwise unused previous-schedule cells with the
                // digest. Generation shifts this slice to the next compression.
                row.extend(wide.h_out.iter().flatten().copied().map(Some));
                row.extend([None; 8 * 32]);
        } else {
            row.extend(
                wide.w[start - 16..start]
                    .iter()
                    .flatten()
                    .copied()
                    .map(Some),
            );
        }
        row.extend(wide.w[start..end].iter().flatten().copied().map(Some));
        for auxiliary in [&wide.sched_sigma0, &wide.sched_sigma1, &wide.sched_tmp] {
            if start == 0 {
                row.extend([None; 32]);
            } else {
                row.extend(
                    auxiliary[start - 16..end - 16]
                        .iter()
                        .flatten()
                        .copied()
                        .map(Some),
                );
            }
        }
        for round in &wide.rounds[start..end] {
            for field in [
                &round.sigma1_e,
                &round.ch,
                &round.tmp1,
                &round.t1,
                &round.sigma0_a,
                &round.maj,
            ] {
                row.extend(field.iter().copied().map(Some));
            }
        }
        groups.push(row);
    }
    groups
}

// Periodic phase selects exactly the three internal boundaries of a compression.
struct CarryAir;

const INPUT: usize = 16;
const CHAIN: usize = 20 * 32;
const SCHEDULE: usize = 16 * 32;
const WIDTH: usize = INPUT + 2 * CHAIN + 2 * SCHEDULE + 3 * 32 + 16 * 12;
const OUTPUT: usize = INPUT + 2 * CHAIN;

impl<F: Field> BaseAir<F> for CarryAir {
    fn width(&self) -> usize {
        WIDTH
    }
    fn num_periodic_columns(&self) -> usize {
        2
    }
    fn periodic_columns(&self) -> Cow<'_, [Vec<F>]> {
        Cow::Owned(vec![
            vec![F::ONE, F::ONE, F::ONE, F::ZERO],
            vec![F::ONE, F::ZERO, F::ZERO, F::ZERO],
        ])
    }
}

impl<AB: AirBuilder> Air<AB> for CarryAir
where
    AB::F: Field,
{
    fn eval(&self, builder: &mut AB) {
        let main = builder.main();
        let current = main.current_slice();
        let next = main.next_slice();
        let first: AB::Expr = builder.periodic_values()[1].into();
        let last = AB::Expr::ONE - builder.periodic_values()[0].into();
        let pack = |offset: usize| {
            pack_bits_le::<AB::Expr, _, _>(current[offset..offset + 16].iter().copied())
        };
        for word in 0..8 {
            let base = INPUT + (word / 4) * CHAIN + (3 - word % 4) * 32;
            let tail = base + 16 * 32;
            let output = OUTPUT + word * 32;
            for bit in 0..32 {
                builder.when(first.clone()).assert_bool(current[base + bit]);
                builder.when(last.clone()).assert_bool(current[tail + bit]);
                builder
                    .when(last.clone())
                    .assert_bool(next[output + bit]);
            }
            for limb in 0..2 {
                builder
                    .when(first.clone())
                    .assert_eq(current[2 * word + limb], pack(base + 16 * limb));
            }
            // Low and full differences must encode a single modular-add carry.
            let digest = |offset: usize| pack_bits_le::<AB::Expr, _, _>(next[offset..offset + 16].iter().copied());
            let low = digest(output) - current[2 * word] - pack(tail);
            let high = digest(output + 16) - current[2 * word + 1] - pack(tail + 16);
            let full = low.clone() + high.mul_2exp_u64(16);
            let mut finalize = builder.when(last.clone());
            finalize.assert_zero(low.clone() * (low + AB::Expr::from_u32(1 << 16)));
            finalize.assert_zero(full.clone() * (full + AB::Expr::ONE.mul_2exp_u64(32)));
        }
        let schedule = INPUT + 2 * CHAIN;
        let auxiliary = schedule + 2 * SCHEDULE;
        let word = |index: usize| &current[schedule + index * 32..schedule + (index + 1) * 32];
        for i in 0..16 {
            for &bit in word(i + 16) {
                builder.assert_bool(bit);
            }
            let mut expand = builder.when(AB::Expr::ONE - first.clone());
            for (base, input, rot1, rot2, shift) in [
                (auxiliary, word(i + 1), 7, 18, 3),
                (auxiliary + 32, word(i + 14), 17, 19, 10),
            ] {
                for limb in 0..2 {
                    let bits = (16 * limb..16 * limb + 16).map(|j| {
                        let a: AB::Expr = input[(j + rot1) % 32].into();
                        let b: AB::Expr = input[(j + rot2) % 32].into();
                        let c = input.get(j + shift).map_or(AB::Expr::ZERO, |&v| v.into());
                        a.xor3(&b, &c)
                    });
                    expand.assert_eq(
                        current[base + 2 * i + limb],
                        pack_bits_le::<AB::Expr, _, _>(bits),
                    );
                }
            }
            let tmp: &[AB::Var; 2] = current[auxiliary + 64 + 2 * i..auxiliary + 66 + 2 * i]
                .try_into()
                .unwrap();
            let sigma1: &[AB::Var; 2] = current[auxiliary + 32 + 2 * i..auxiliary + 34 + 2 * i]
                .try_into()
                .unwrap();
            let packed_word = |index: usize, limb: usize| pack(schedule + index * 32 + 16 * limb);
            p3_air::utils::add2(
                &mut expand,
                tmp,
                sigma1,
                &std::array::from_fn(|limb| packed_word(i + 9, limb)),
            );
            let difference = |limb| {
                packed_word(i + 16, limb)
                    - tmp[limb]
                    - current[auxiliary + 2 * i + limb]
                    - packed_word(i, limb)
            };
            let low: AB::Expr = difference(0);
            let full = low.clone() + difference(1).mul_2exp_u64(16);
            for (delta, shift) in [(low, 16), (full, 32)] {
                let unit = AB::Expr::ONE.mul_2exp_u64(shift);
                expand.assert_zero(
                    delta.clone() * (delta.clone() + unit.clone()) * (delta + unit.double()),
                );
            }
        }
        let mut link = builder.when(builder.periodic_values()[0]);
        for i in 0..INPUT {
            link.assert_eq(current[i], next[i]);
        }
        for base in [INPUT, INPUT + CHAIN] {
            for bit in 0..4 * 32 {
                link.assert_eq(current[base + 16 * 32 + bit], next[base + bit]);
            }
        }
        let old_words = INPUT + 2 * CHAIN;
        for i in 0..SCHEDULE {
            link.assert_eq(current[old_words + SCHEDULE + i], next[old_words + i]);
        }
    }
}

struct RoundAir;

impl<F: Field> BaseAir<F> for RoundAir {
    fn width(&self) -> usize {
        WIDTH
    }
    fn num_periodic_columns(&self) -> usize {
        32
    }
    fn periodic_columns(&self) -> Cow<'_, [Vec<F>]> {
        Cow::Owned(
            (0..32)
                .map(|column| {
                    (0..4)
                        .map(|phase| {
                            let k = p3_sha256_air::SHA256_K[phase * 16 + column / 2];
                            F::from_u32((k >> (16 * (column % 2))) & 0xffff)
                        })
                        .collect()
                })
                .collect(),
        )
    }
}

impl<AB: AirBuilder> Air<AB> for RoundAir
where
    AB::F: Field,
{
    fn eval(&self, builder: &mut AB) {
        let main = builder.main();
        let row = main.current_slice();
        let schedule = INPUT + 2 * CHAIN + SCHEDULE;
        let pack =
            |offset| pack_bits_le::<AB::Expr, _, _>(row[offset..offset + 16].iter().copied());
        for t in 0..16 {
            let a = INPUT + 32 * (t + 3);
            let e = a + CHAIN;
            let aux = schedule + SCHEDULE + 3 * 32 + t * 12;
            let limbs = |offset: usize| -> &[AB::Var; 2] {
                row[aux + offset..aux + offset + 2].try_into().unwrap()
            };
            for limb in 0..2 {
                let bits = 16 * limb..16 * limb + 16;
                for (base, rot, offset) in [(e, [6, 11, 25], 0), (a, [2, 13, 22], 8)] {
                    let sigma = bits.clone().map(|i| {
                        let [x, y, z] =
                            rot.map(|r| -> AB::Expr { row[base + (i + r) % 32].into() });
                        x.xor3(&y, &z)
                    });
                    builder.assert_eq(limbs(offset)[limb], pack_bits_le::<AB::Expr, _, _>(sigma));
                }
                let choose = bits.clone().map(|i| {
                    let x: AB::Expr = row[e + i].into();
                    x.clone() * row[e - 32 + i] + (AB::Expr::ONE - x) * row[e - 64 + i]
                });
                let majority = bits.map(|i| {
                    let x: AB::Expr = row[a + i].into();
                    let y: AB::Expr = row[a - 32 + i].into();
                    x.clone() * y.clone() + x.xor(&y) * row[a - 64 + i]
                });
                builder.assert_eq(limbs(2)[limb], pack_bits_le::<AB::Expr, _, _>(choose));
                builder.assert_eq(limbs(10)[limb], pack_bits_le::<AB::Expr, _, _>(majority));
            }
            let packed = |base| std::array::from_fn(|j| pack(base + 16 * j));
            let constants = std::array::from_fn(|j: usize| {
                builder.periodic_values()[builder.periodic_values().len() - 32 + 2 * t + j].into()
            });
            p3_air::utils::add3(
                builder,
                limbs(4),
                limbs(0),
                &limbs(2).map(Into::into),
                &packed(e - 96),
            );
            p3_air::utils::add3(
                builder,
                limbs(6),
                limbs(4),
                &constants,
                &packed(schedule + t * 32),
            );
            for base in [a, e] {
                for &bit in &row[base + 32..base + 64] {
                    builder.assert_bool(bit);
                }
                let diff = |j: usize| {
                    let value = pack(base + 32 + 16 * j) - limbs(6)[j];
                    if base == a {
                        value - limbs(8)[j] - limbs(10)[j]
                    } else {
                        value - pack(a - 96 + 16 * j)
                    }
                };
                let low = diff(0);
                let full = low.clone() + diff(1).mul_2exp_u64(16);
                for (delta, shift) in [(low, 16), (full, 32)] {
                    let unit = AB::Expr::ONE.mul_2exp_u64(shift);
                    let check = delta.clone() * (delta.clone() + unit.clone());
                    builder.assert_zero(if base == a {
                        check * (delta + unit.double())
                    } else {
                        check
                    });
                }
            }
        }
    }
}

pub struct BoundRounds(pub super::BoundCompression);

impl<F: Field> BaseAir<F> for BoundRounds {
    fn width(&self) -> usize {
        WIDTH
    }
    fn num_periodic_columns(&self) -> usize {
        34
    }
    fn periodic_columns(&self) -> Cow<'_, [Vec<F>]> {
        let mut columns = <CarryAir as BaseAir<F>>::periodic_columns(&CarryAir).into_owned();
        columns.extend(<RoundAir as BaseAir<F>>::periodic_columns(&RoundAir).into_owned());
        Cow::Owned(columns)
    }
    fn preprocessed_width(&self) -> usize {
        70
    }
    fn preprocessed_next_row_columns(&self) -> Vec<usize> {
        vec![]
    }
    fn preprocessed_trace(&self) -> Option<RowMajorMatrix<F>> {
        let values = self
            .0
            .fixed
            .iter()
            .flat_map(|row| (0..4).flat_map(move |_| row.iter().map(|v| F::from_u32(*v))))
            .collect();
        Some(RowMajorMatrix::new(values, 70))
    }
}

impl<AB: AirBuilder> Air<AB> for BoundRounds
where
    AB::F: Field,
{
    fn eval(&self, builder: &mut AB) {
        CarryAir.eval(builder);
        RoundAir.eval(builder);
        let main = builder.main();
        let row = main.current_slice();
        let next = main.next_slice();
        let fixed = builder.preprocessed().current_slice().to_vec();
        let first: AB::Expr = builder.periodic_values()[1].into();
        let last = AB::Expr::ONE - builder.periodic_values()[0].into();
        let block = INPUT + 2 * CHAIN + SCHEDULE;
        let out = OUTPUT;
        let pack = |cells: &[AB::Var], offset: usize| {
            pack_bits_le::<AB::Expr, _, _>(cells[offset..offset + 16].iter().copied())
        };
        for half in 0..32 {
            let mut pin = first.clone();
            let wire = half ^ 1;
            if (11..27).contains(&wire) {
                pin *= AB::Expr::ONE - fixed[if wire < 19 { 64 } else { 66 }].into();
            }
            builder
                .when(pin)
                .assert_eq(pack(row, block + 16 * half), fixed[half]);
        }
        for half in 0..16 {
            builder
                .when(first.clone() * (AB::Expr::ONE - fixed[68].into()))
                .assert_eq(row[half], fixed[32 + half]);
            let digest = pack(next, out + 16 * half);
            builder
                .when(
                    last.clone()
                        * (AB::Expr::ONE - fixed[65].into() - fixed[67].into() - fixed[69].into()),
                )
                .assert_eq(digest.clone(), fixed[48 + half]);
            builder
                .when(last.clone() * fixed[69])
                .assert_eq(digest, next[half]);
        }
        for half in 0..8 {
            for (offset, flag) in [(11, 65), (19, 67)] {
                builder.when(last.clone() * fixed[flag]).assert_eq(
                    pack(next, out + 16 * (half ^ 1)),
                    pack(next, block + 16 * ((offset + half) ^ 1)),
                );
            }
        }
    }
}

pub fn generate<T: p3_field::PrimeField64>(records: &[[u32; 32]]) -> RowMajorMatrix<T> {
    let height = records.len().next_power_of_two().max(2);
    let group = 4 * WIDTH;
    let mut values = T::zero_vec(height * group);
    // Consecutive projected cells often come from one contiguous wide range.
    // Zero padding is already initialized in the destination.
    let mut copies: Vec<(usize, usize, usize)> = Vec::new();
    for (dst, src) in projection().into_iter().flatten().enumerate() {
        if let Some(src) = src {
            if let Some((d, s, len)) = copies.last_mut() {
                if *d + *len == dst && *s + *len == src {
                    *len += 1;
                    continue;
                }
            }
            copies.push((dst, src, 1));
        }
    }
    use p3_maybe_rayon::prelude::*;
    let (actual, padding) = values.split_at_mut(records.len() * group);
    actual.par_chunks_mut(64 * group).zip(records.par_chunks(64)).for_each(|(dest, batch)| {
        let mut inputs: Vec<[u32; 24]> =
            batch.iter().map(|r| r[..24].try_into().unwrap()).collect();
        inputs.resize(batch.len().next_power_of_two(), inputs[0]);
        let wide = p3_sha256_air::generate_trace_rows::<T>(inputs, 0);
        for (output, row) in dest.chunks_exact_mut(group).zip(wide.values.chunks_exact(NUM_SHA256_COLS)) {
            for &(dst, src, len) in &copies {
                output[dst..dst + len].copy_from_slice(&row[src..src + len]);
            }
        }
    });
    padding.par_chunks_mut(group).for_each(|row| row.copy_from_slice(&actual[..group]));
    // Each final phase reads its digest from the following first phase.
    // The trace is cyclic, including the final padding compression.
    let last = values.len() - group + OUTPUT;
    let mut carry: [T; 256] = values[last..last + 256].try_into().unwrap();
    for compression in values.chunks_exact_mut(group) {
        carry.swap_with_slice(&mut compression[OUTPUT..OUTPUT + 256]);
    }
    RowMajorMatrix::new(values, WIDTH)
}

pub fn check<T: Field + Default>(trace: &[T]) {
    let groups = projection();
    let width = groups[0].len();
    assert_eq!(width, WIDTH);
    assert!(groups.iter().all(|g| g.len() == width));
    let mut inverse = vec![None; NUM_SHA256_COLS];
    for (pos, index) in groups.iter().flatten().enumerate() {
        if let Some(index) = index {
            inverse[*index] = Some(pos);
        }
    }
    let inverse: Vec<_> = inverse.into_iter().map(Option::unwrap).collect();
    assert_eq!(trace.len() % NUM_SHA256_COLS, 0);
    let mut projected = RowMajorMatrix::new(vec![T::default(); 4 * width], width);
    for original in trace.chunks_exact(NUM_SHA256_COLS) {
        for (dest, index) in projected.values.iter_mut().zip(groups.iter().flatten()) {
            *dest = index.map_or_else(T::default, |i| original[i]);
        }
        check_constraints(&CarryAir, &projected, &[]);
        check_constraints(&RoundAir, &projected, &[]);
        assert!(
            original
                .iter()
                .zip(&inverse)
                .all(|(v, &i)| *v == projected.values[i])
        );
    }
    let rows = trace.len() / NUM_SHA256_COLS * 4;
    println!(
        "rounds_per_row=16 width={width} rows={rows} witness_bytes={}",
        rows * width * size_of::<T>()
    );
}

#[cfg(test)]
mod tests {
    use super::*;
    use p3_baby_bear::BabyBear;
    use p3_field::PrimeCharacteristicRing;

    #[test]
    fn rejects_changed_round_auxiliaries_and_outputs() {
        let input = std::array::from_fn(|i| (i as u32 + 1).wrapping_mul(0x9e3779b9));
        let original = p3_sha256_air::generate_trace_rows::<BabyBear>(vec![input, input], 0);
        let values = projection()
            .into_iter()
            .flatten()
            .map(|i| i.map_or(BabyBear::ZERO, |index| original.values[index]))
            .collect();
        let mut trace = RowMajorMatrix::new(values, WIDTH);
        check_constraints(&RoundAir, &trace, &[]);
        let aux = INPUT + 2 * CHAIN + 2 * SCHEDULE + 3 * 32;
        for phase in 0..4 {
            for column in [
                aux,
                aux + 2,
                aux + 4,
                aux + 6,
                aux + 8,
                aux + 10,
                INPUT + 4 * 32,
                INPUT + CHAIN + 4 * 32,
            ] {
                let index = phase * WIDTH + column;
                trace.values[index] += BabyBear::ONE;
                assert!(
                    std::panic::catch_unwind(|| check_constraints(&RoundAir, &trace, &[])).is_err()
                );
                trace.values[index] -= BabyBear::ONE;
            }
        }
    }

    #[test]
    fn rejects_consistently_carried_wrong_schedule_word() {
        let mut trace = RowMajorMatrix::new(vec![BabyBear::ZERO; 4 * WIDTH], WIDTH);
        let schedule = INPUT + 2 * CHAIN;
        for phase in 1..4 {
            trace.values[phase * WIDTH + schedule + SCHEDULE] = BabyBear::ONE;
            if phase < 3 {
                trace.values[(phase + 1) * WIDTH + schedule] = BabyBear::ONE;
            }
            assert!(
                std::panic::catch_unwind(|| check_constraints(&CarryAir, &trace, &[])).is_err()
            );
            trace.values.fill(BabyBear::ZERO);
        }
    }

    #[test]
    fn final_feed_forward_wraps_and_rejects_changed_limbs() {
        let mut trace = RowMajorMatrix::new(vec![BabyBear::ZERO; 4 * WIDTH], WIDTH);
        // H0 = 0xffffffff, final a = 1, output H0 = 0.
        for phase in 0..4 {
            trace.values[phase * WIDTH..phase * WIDTH + 2].fill(BabyBear::from_u32(65535));
        }
        let initial = INPUT + 3 * 32;
        trace.values[initial..initial + 32].fill(BabyBear::ONE);
        trace.values[3 * WIDTH + initial + 16 * 32] = BabyBear::ONE;
        check_constraints(&CarryAir, &trace, &[]);
        for cell in [initial, initial + 16, OUTPUT, OUTPUT + 16] {
            let before = trace.values[cell];
            trace.values[cell] = BabyBear::ONE - before;
            assert!(
                std::panic::catch_unwind(|| check_constraints(&CarryAir, &trace, &[])).is_err()
            );
            trace.values[cell] = before;
        }
    }

    #[test]
    fn binds_digest_across_compressions_padding_and_wraparound() {
        let records: Vec<[u32; 32]> = (1..=3u32)
            .map(|seed| std::array::from_fn(|i| (seed + i as u32).wrapping_mul(0x9e3779b9)))
            .collect();
        let mut trace = generate::<BabyBear>(&records);
        check_constraints(&CarryAir, &trace, &[]);
        // Three real compressions pad to four. Group zero holds the last
        // padding digest, and group three holds the last real digest.
        for group in 0..4 {
            let index = group * 4 * WIDTH + OUTPUT;
            let before = trace.values[index];
            trace.values[index] = BabyBear::ONE - before;
            assert!(
                std::panic::catch_unwind(|| check_constraints(&CarryAir, &trace, &[])).is_err()
            );
            trace.values[index] = before;
        }
    }

    #[test]
    fn rejects_broken_carries_at_each_internal_boundary() {
        let mut trace = RowMajorMatrix::new(vec![BabyBear::ZERO; 4 * WIDTH], WIDTH);
        check_constraints(&CarryAir, &trace, &[]);
        for row in 1..4 {
            for column in [0, INPUT, INPUT + CHAIN, INPUT + 2 * CHAIN] {
                let cell = row * WIDTH + column;
                trace.values[cell] = BabyBear::ONE;
                assert!(
                    std::panic::catch_unwind(|| check_constraints(&CarryAir, &trace, &[])).is_err()
                );
                trace.values[cell] = BabyBear::ZERO;
            }
        }
    }
}
