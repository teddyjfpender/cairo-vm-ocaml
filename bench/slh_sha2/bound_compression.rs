// Build as an example of p3-sha256-air at Plonky3 0d803737b681774186cd283b1fd2d8e493655c82.
use p3_air::utils::pack_bits_le;
use p3_air::{Air, AirBuilder, BaseAir, WindowAccess};
use p3_baby_bear::BabyBear as F;
use p3_challenger::{HashChallenger, SerializingChallenger32};
use p3_commit::ExtensionMmcs;
use p3_field::{PrimeCharacteristicRing, extension::BinomialExtensionField};
use p3_fri::{FriParameters, TwoAdicFriPcs};
use p3_keccak::{Keccak256Hash, KeccakF};
use p3_merkle_tree::MerkleTreeMmcs;
use p3_sha256_air::{NUM_SHA256_COLS, Sha256Air, Sha256Cols, generate_trace_rows};
use p3_symmetric::{CompressionFunctionFromHasher, PaddingFreeSponge, SerializingHasher};
use p3_uni_stark::{StarkConfig, prove, verify};
use std::borrow::Borrow;
use std::io::{self, BufRead};
use std::time::Instant;

struct BoundCompression;
impl<T> BaseAir<T> for BoundCompression {
    fn width(&self) -> usize {
        NUM_SHA256_COLS
    }
    fn num_public_values(&self) -> usize {
        64
    }
    fn main_next_row_columns(&self) -> Vec<usize> {
        vec![]
    }
}
impl<AB: AirBuilder> Air<AB> for BoundCompression {
    fn eval(&self, builder: &mut AB) {
        Sha256Air.eval(builder);
        let main = builder.main();
        let row: &Sha256Cols<AB::Var> = main.current_slice().borrow();
        let public = builder.public_values().to_vec();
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
    let line = io::stdin()
        .lock()
        .lines()
        .map(Result::unwrap)
        .find(|s| s.len() == 256)
        .expect("expected fixture.exe records");
    let words: Vec<_> = (0..32)
        .map(|i| u32::from_str_radix(&line[8 * i..8 * i + 8], 16).unwrap())
        .collect();
    let mut public: Vec<_> = words
        .iter()
        .flat_map(|w| [F::from_u32(w & 65535), F::from_u32(w >> 16)])
        .collect();
    type Challenge = BinomialExtensionField<F, 4>;
    let hash = PaddingFreeSponge::<KeccakF, 25, 17, 4>::new(KeccakF {});
    let mmcs =
        MerkleTreeMmcs::<[F; p3_keccak::VECTOR_LEN], [u64; p3_keccak::VECTOR_LEN], _, _, 2, 4>::new(
            SerializingHasher::new(hash),
            CompressionFunctionFromHasher::new(hash),
            3,
        );
    let fri = FriParameters::new_benchmark(ExtensionMmcs::<F, Challenge, _>::new(mmcs.clone()));
    let trace = generate_trace_rows::<F>(vec![words[..24].try_into().unwrap(); 2], fri.log_blowup);
    let challenger = SerializingChallenger32::<F, HashChallenger<u8, _, 32>>::from_hasher(
        vec![],
        Keccak256Hash {},
    );
    let config = StarkConfig::new(
        TwoAdicFriPcs::new(p3_dft::Radix2Bowers, mmcs, fri),
        challenger,
    );
    let begin = Instant::now();
    let proof = prove(&config, &BoundCompression, trace, &public).unwrap();
    let proved = begin.elapsed();
    let begin = Instant::now();
    verify(&config, &BoundCompression, &proof, &public).unwrap();
    println!(
        "width={NUM_SHA256_COLS} rows=2 prove={proved:?} verify={:?}",
        begin.elapsed()
    );
    for pos in [0, 32, 48] {
        public[pos] += F::ONE;
        assert!(verify(&config, &BoundCompression, &proof, &public).is_err());
        public[pos] -= F::ONE;
    }
}
