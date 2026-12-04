//! Witness layout experiment for four rows of sixteen SHA-256 rounds.
//! Indices identify the original witness cells so every carried value can
//! be compared with its source before new transition constraints are written.
use p3_sha256_air::{NUM_SHA256_COLS, Sha256Cols};
use std::borrow::Borrow;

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

pub fn check<T: Copy + Default + Eq>(trace: &[T]) {
    let groups = projection();
    let width = groups[0].len();
    assert!(groups.iter().all(|g| g.len() == width));
    let mut inverse = vec![None; NUM_SHA256_COLS];
    for (pos, index) in groups.iter().flatten().enumerate() {
        if let Some(index) = index {
            inverse[*index] = Some(pos);
        }
    }
    let inverse: Vec<_> = inverse.into_iter().map(Option::unwrap).collect();
    assert_eq!(trace.len() % NUM_SHA256_COLS, 0);
    let mut projected = vec![T::default(); 4 * width];
    for original in trace.chunks_exact(NUM_SHA256_COLS) {
        for (dest, index) in projected.iter_mut().zip(groups.iter().flatten()) {
            *dest = index.map_or_else(T::default, |i| original[i]);
        }
        assert!(
            original
                .iter()
                .zip(&inverse)
                .all(|(v, &i)| *v == projected[i])
        );
    }
    let rows = trace.len() / NUM_SHA256_COLS * 4;
    println!(
        "rounds_per_row=16 width={width} rows={rows} witness_bytes={}",
        rows * width * size_of::<T>()
    );
}
