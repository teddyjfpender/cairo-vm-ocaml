// Build as an example of p3-sha256-air at Plonky3 0d803737b681774186cd283b1fd2d8e493655c82.
use p3_air::utils::pack_bits_le;
use p3_air::{Air, AirBuilder, BaseAir, WindowAccess};
use p3_baby_bear::BabyBear as F;
use p3_challenger::{HashChallenger, SerializingChallenger32};
use p3_commit::ExtensionMmcs;
use p3_field::{PrimeCharacteristicRing, extension::BinomialExtensionField};
use p3_fri::{FriParameters, TwoAdicFriPcs};
use p3_keccak::{Keccak256Hash, KeccakF};
use p3_matrix::dense::RowMajorMatrix;
use p3_merkle_tree::MerkleTreeMmcs;
use p3_sha256_air::{NUM_SHA256_COLS, Sha256Air, Sha256Cols, generate_trace_rows};
use p3_symmetric::{CompressionFunctionFromHasher, PaddingFreeSponge, SerializingHasher};
use p3_uni_stark::{
    StarkConfig, prove_with_preprocessed, setup_preprocessed, verify_with_preprocessed,
};
use std::borrow::Borrow;
use std::io::{self, BufRead};
use std::time::Instant;

struct BoundCompression {
    fixed: Vec<[u32; 66]>,
}

impl BoundCompression {
    fn layer(records: &[[u32; 32]]) -> Self {
        let mut fixed = Vec::new();
        let mut continuation = false;
        for (index, row) in records.iter().enumerate() {
            // Row zero initializes the seed. Every WOTS chain runs through step 14.
            let link_next = index != 0 && (row[5] >> 16) < 14;
            let mut cells = [0; 66];
            for (i, w) in row.iter().enumerate() {
                cells[2 * i] = w & 65535;
                cells[2 * i + 1] = w >> 16;
            }
            if continuation {
                for half in 11..19 {
                    cells[half ^ 1] = 0;
                }
            }
            if link_next {
                cells[48..64].fill(0);
            }
            cells[64] = u32::from(continuation);
            cells[65] = u32::from(link_next);
            fixed.push(cells);
            continuation = link_next;
        }
        assert!(!continuation, "incomplete WOTS chain");
        fixed.resize(records.len().next_power_of_two().max(2), fixed[0]);
        Self { fixed }
    }
}
impl<T: PrimeCharacteristicRing + Send + Sync> BaseAir<T> for BoundCompression {
    fn width(&self) -> usize {
        NUM_SHA256_COLS
    }
    fn preprocessed_width(&self) -> usize {
        66
    }
    fn preprocessed_next_row_columns(&self) -> Vec<usize> {
        vec![]
    }
    fn preprocessed_trace(&self) -> Option<RowMajorMatrix<T>> {
        Some(RowMajorMatrix::new(
            self.fixed
                .iter()
                .flatten()
                .map(|w| T::from_u32(*w))
                .collect(),
            66,
        ))
    }
}
impl<AB: AirBuilder> Air<AB> for BoundCompression
where
    AB::F: Send + Sync,
{
    fn eval(&self, builder: &mut AB) {
        Sha256Air.eval(builder);
        let main = builder.main();
        let row: &Sha256Cols<AB::Var> = main.current_slice().borrow();
        let public = builder.preprocessed().current_slice().to_vec();
        for i in 0..16 {
            for limb in 0..2 {
                let start = limb * 16;
                let bits = &row.w[i][start..start + 16];
                let column = 2 * i + limb;
                let word = pack_bits_le::<AB::Expr, _, _>(bits.iter().copied());
                if (11..19).contains(&(column ^ 1)) {
                    builder
                        .when(AB::Expr::ONE - public[64].into())
                        .assert_eq(word, public[column]);
                } else {
                    builder.assert_eq(word, public[column]);
                }
            }
        }
        for i in 0..8 {
            for limb in 0..2 {
                builder.assert_eq(row.h_in[i][limb], public[32 + 2 * i + limb]);
                let start = limb * 16;
                let bits = &row.h_out[i][start..start + 16];
                builder.when(AB::Expr::ONE - public[65].into()).assert_eq(
                    pack_bits_le::<AB::Expr, _, _>(bits.iter().copied()),
                    public[48 + 2 * i + limb],
                );
            }
        }
        let next: &Sha256Cols<AB::Var> = main.next_slice().borrow();
        for half in 0..8 {
            let src = (half ^ 1) % 2 * 16;
            let dest_half = (11 + half) ^ 1;
            let dest = dest_half % 2 * 16;
            let output = &row.h_out[half / 2][src..src + 16];
            let input = &next.w[dest_half / 2][dest..dest + 16];
            builder.when(public[65]).assert_eq(
                pack_bits_le::<AB::Expr, _, _>(output.iter().copied()),
                pack_bits_le::<AB::Expr, _, _>(input.iter().copied()),
            );
        }
    }
}

fn read_records(input: impl BufRead) -> Vec<[u32; 32]> {
    let mut records = Vec::new();
    for line in input.lines().map(Result::unwrap) {
        if line.starts_with("chain 1 ") {
            break;
        }
        if line.starts_with("chain 0 ") {
            continue;
        }
        assert_eq!(line.len(), 256);
        records.push(std::array::from_fn(|i| {
            u32::from_str_radix(&line[8 * i..8 * i + 8], 16).unwrap()
        }));
    }
    records
}

fn main() {
    let mut records = read_records(io::stdin().lock());
    let path = std::env::args()
        .nth(1)
        .expect("expected independently prepared verifier table");
    let statement = read_records(io::BufReader::new(std::fs::File::open(path).unwrap()));
    let count = records.len();
    assert_eq!(count, statement.len());
    assert!(count > 0);
    let height = count.next_power_of_two().max(2);
    let air = BoundCompression::layer(&statement);
    records.resize(height, records[0]);
    type Challenge = BinomialExtensionField<F, 4>;
    let hash = PaddingFreeSponge::<KeccakF, 25, 17, 4>::new(KeccakF {});
    let mmcs =
        MerkleTreeMmcs::<[F; p3_keccak::VECTOR_LEN], [u64; p3_keccak::VECTOR_LEN], _, _, 2, 4>::new(
            SerializingHasher::new(hash),
            CompressionFunctionFromHasher::new(hash),
            3,
        );
    let fri = FriParameters::new_benchmark(ExtensionMmcs::<F, Challenge, _>::new(mmcs.clone()));
    let generation = Instant::now();
    let trace = generate_trace_rows::<F>(
        records
            .iter()
            .map(|row| row[..24].try_into().unwrap())
            .collect(),
        fri.log_blowup,
    );
    assert_eq!(trace.values.len(), height * NUM_SHA256_COLS);
    let generation = generation.elapsed();
    let challenger = SerializingChallenger32::<F, HashChallenger<u8, _, 32>>::from_hasher(
        vec![],
        Keccak256Hash {},
    );
    let config = StarkConfig::new(
        TwoAdicFriPcs::new(p3_dft::Radix2Bowers, mmcs, fri),
        challenger,
    );
    let begin = Instant::now();
    let bits = height.ilog2() as usize;
    let (data, vk) = setup_preprocessed(&config, &air, bits).unwrap().unwrap();
    let setup = begin.elapsed();
    let begin = Instant::now();
    let proof = prove_with_preprocessed(&config, &air, trace, &[], Some(&data)).unwrap();
    let proved = begin.elapsed();
    let begin = Instant::now();
    verify_with_preprocessed(&config, &air, &proof, &[], Some(&vk)).unwrap();
    println!(
        "records={count} width={NUM_SHA256_COLS} rows={height} trace={generation:?} setup={setup:?} prove={proved:?} verify={:?}",
        begin.elapsed()
    );
    // Both compressed rows remain individually valid. The new input disagrees
    // only with the preceding truncated output and changes the following link.
    let interior = air
        .fixed
        .iter()
        .position(|row| row[64] == 1 && row[65] == 1)
        .unwrap();
    records[interior][6] ^= 1;
    let invalid = generate_trace_rows::<F>(
        records
            .iter()
            .map(|row| row[..24].try_into().unwrap())
            .collect(),
        0,
    );
    if let Ok(invalid_proof) = prove_with_preprocessed(&config, &air, invalid, &[], Some(&data)) {
        assert!(verify_with_preprocessed(&config, &air, &invalid_proof, &[], Some(&vk)).is_err());
    }
    let mut altered = air;
    for word in [0, 32, 48] {
        altered.fixed[0][word] ^= 1;
        let (_, wrong_vk) = setup_preprocessed(&config, &altered, bits)
            .unwrap()
            .unwrap();
        assert!(verify_with_preprocessed(&config, &altered, &proof, &[], Some(&wrong_vk)).is_err());
        altered.fixed[0][word] ^= 1;
    }
}
