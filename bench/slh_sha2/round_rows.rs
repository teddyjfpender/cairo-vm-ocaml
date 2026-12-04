//! Witness layout experiment for four rows of sixteen SHA-256 rounds.
//! Indices identify the original witness cells so every carried value can
//! be compared with its source before new transition constraints are written.
use p3_air::{Air, AirBuilder, BaseAir, WindowAccess, check_constraints};
use p3_field::Field;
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
            row.extend([None; 16 * 32]);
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
        if end == 64 {
            row.extend(wide.h_out.iter().flatten().copied().map(Some));
        } else {
            row.extend([None; 256]);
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
const WIDTH: usize = INPUT + 2 * CHAIN + 2 * SCHEDULE + 3 * 32 + 16 * 12 + 256;

impl<F: Field> BaseAir<F> for CarryAir {
    fn width(&self) -> usize {
        WIDTH
    }
    fn num_periodic_columns(&self) -> usize {
        1
    }
    fn periodic_columns(&self) -> Cow<'_, [Vec<F>]> {
        Cow::Owned(vec![vec![F::ONE, F::ONE, F::ONE, F::ZERO]])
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
