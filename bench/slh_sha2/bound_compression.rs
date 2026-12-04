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

struct BoundCompression(Vec<[u32; 32]>);
impl<T: PrimeCharacteristicRing + Send + Sync> BaseAir<T> for BoundCompression {
    fn width(&self) -> usize {
        NUM_SHA256_COLS
    }
    fn preprocessed_width(&self) -> usize {
        64
    }
    fn preprocessed_next_row_columns(&self) -> Vec<usize> {
        vec![]
    }
    fn preprocessed_trace(&self) -> Option<RowMajorMatrix<T>> {
        Some(RowMajorMatrix::new(
            self.0
                .iter()
                .flatten()
                .flat_map(|w| [T::from_u32(w & 65535), T::from_u32(w >> 16)])
                .collect(),
            64,
        ))
    }
    fn main_next_row_columns(&self) -> Vec<usize> {
        vec![]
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
                builder.assert_eq(
                    pack_bits_le::<AB::Expr, _, _>(bits.iter().copied()),
                    public[2 * i + limb],
                );
            }
        }
        for i in 0..8 {
            for limb in 0..2 {
                builder.assert_eq(row.h_in[i][limb], public[32 + 2 * i + limb]);
                let start = limb * 16;
                let bits = &row.h_out[i][start..start + 16];
                builder.assert_eq(
                    pack_bits_le::<AB::Expr, _, _>(bits.iter().copied()),
                    public[48 + 2 * i + limb],
                );
            }
        }
    }
}

fn main() {
    let mut records = Vec::new();
    for line in io::stdin().lock().lines().map(Result::unwrap) {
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
    let count = records.len();
    assert!(count > 0);
    let height = count.next_power_of_two().max(2);
    records.resize(height, records[count - 1]);
    let air = BoundCompression(records);
    type Challenge = BinomialExtensionField<F, 4>;
    let hash = PaddingFreeSponge::<KeccakF, 25, 17, 4>::new(KeccakF {});
    let mmcs =
        MerkleTreeMmcs::<[F; p3_keccak::VECTOR_LEN], [u64; p3_keccak::VECTOR_LEN], _, _, 2, 4>::new(
            SerializingHasher::new(hash),
            CompressionFunctionFromHasher::new(hash),
            3,
        );
    let fri = FriParameters::new_benchmark(ExtensionMmcs::<F, Challenge, _>::new(mmcs.clone()));
    let trace = generate_trace_rows::<F>(
        air.0
            .iter()
            .map(|row| row[..24].try_into().unwrap())
            .collect(),
        fri.log_blowup,
    );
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
        "records={count} width={NUM_SHA256_COLS} rows={height} setup={setup:?} prove={proved:?} verify={:?}",
        begin.elapsed()
    );
    let mut altered = air;
    for word in [0, 16, 24] {
        altered.0[count / 2][word] ^= 1;
        let (_, wrong_vk) = setup_preprocessed(&config, &altered, bits)
            .unwrap()
            .unwrap();
        assert!(verify_with_preprocessed(&config, &altered, &proof, &[], Some(&wrong_vk)).is_err());
        altered.0[count / 2][word] ^= 1;
    }
}
