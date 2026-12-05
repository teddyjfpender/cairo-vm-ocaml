// Build as an example of p3-sha256-air at Plonky3 0d803737b681774186cd283b1fd2d8e493655c82.
mod account_binding;
mod round_rows;
use p3_air::utils::pack_bits_le;
use p3_air::{Air, AirBuilder, BaseAir, WindowAccess};
use p3_baby_bear::BabyBear as F;
use p3_challenger::{HashChallenger, SerializingChallenger32};
use p3_commit::ExtensionMmcs;
use p3_field::{PrimeCharacteristicRing, extension::BinomialExtensionField};
use p3_fri::{FriParameters, TwoAdicFriPcs};
use p3_keccak::Keccak256Hash;
#[cfg(not(feature = "blake3-mmcs"))]
use p3_keccak::KeccakF;
use p3_matrix::dense::RowMajorMatrix;
use p3_merkle_tree::MerkleTreeMmcs;
use p3_sha256_air::{NUM_SHA256_COLS, Sha256Air, Sha256Cols, generate_trace_rows};
use p3_symmetric::{CompressionFunctionFromHasher, SerializingHasher};
#[cfg(not(feature = "blake3-mmcs"))]
use p3_symmetric::PaddingFreeSponge;
use p3_uni_stark::{
    StarkConfig, prove_with_preprocessed, setup_preprocessed, verify_with_preprocessed,
};
use std::borrow::Borrow;
use std::io::{self, BufRead};
use std::time::Instant;

struct BoundCompression {
    fixed: Vec<[u32; 70]>,
}

impl BoundCompression {
    fn layer(records: &[[u32; 32]]) -> Self {
        let mut fixed = Vec::new();
        let mut incoming = None;
        let mut blocks_left = 0;
        let mut endpoints = [None; 35];
        let mut leaf_offset = None;
        let mut fors_roots = Vec::new();
        let mut incoming_state = false;
        // Two two-block hashes follow seed initialization. Bind the inner
        // output, R and public seed to the outer MGF1 block.
        assert_eq!(&records[2][24..32], &records[3][8..16]);
        assert_eq!(&records[1][..4], &records[3][..4]);
        assert_eq!(&records[1][4..8], &records[0][..4]);
        assert_eq!(&records[0][..4], &records[3][4..8]);
        assert_eq!(&records[1][16..24], &records[0][16..24]);
        assert_eq!(&records[3][16..24], &records[0][16..24]);
        let block_bytes = |index: usize| -> Vec<u8> {
            records[index][..16]
                .iter()
                .flat_map(|w| w.to_be_bytes())
                .collect()
        };
        let inner_start = block_bytes(1);
        let inner_end = block_bytes(2);
        assert_eq!(&inner_start[48..50], &[0, 0]);
        assert_eq!(inner_end[18], 128);
        assert!(inner_end[19..56].iter().all(|b| *b == 0));
        assert_eq!(&inner_end[56..], &656u64.to_be_bytes());
        let outer_end = block_bytes(4);
        assert_eq!(&outer_end[..5], &[0, 0, 0, 0, 128]);
        assert!(outer_end[5..56].iter().all(|b| *b == 0));
        assert_eq!(&outer_end[56..], &544u64.to_be_bytes());
        let last = records.last().unwrap();
        if last[0] >> 24 == 6 {
            assert_eq!(
                &last[24..28],
                &records[1][8..12],
                "public key root mismatch"
            );
        }
        let digest: Vec<_> = records[4][24..32]
            .iter()
            .flat_map(|w| w.to_be_bytes())
            .collect();
        let tree = u64::from_be_bytes(digest[20..28].try_into().unwrap()) & ((1 << 54) - 1);
        let leaf = u16::from_be_bytes(digest[28..30].try_into().unwrap()) & 511;
        for i in 0..14 {
            let pos = 12 * i / 8;
            let bits = u16::from_be_bytes(digest[pos..pos + 2].try_into().unwrap());
            let mut idx = 4096 * i + ((bits >> (if i % 2 == 0 { 4 } else { 0 })) & 4095) as usize;
            for height in 0..13 {
                let row = &records[5 + 13 * i + height];
                let block: Vec<_> = row[..16].iter().flat_map(|w| w.to_be_bytes()).collect();
                assert_eq!(block[0], 0);
                assert_eq!(&block[1..9], &tree.to_be_bytes());
                assert_eq!(block[9], 3);
                assert_eq!(&block[10..14], &u32::from(leaf).to_be_bytes());
                assert_eq!(&block[14..18], &(height as u32).to_be_bytes());
                assert_eq!(&block[18..22], &(idx as u32).to_be_bytes());
                idx >>= 1;
            }
        }
        for (index, row) in records.iter().enumerate() {
            // Row zero initializes the seed. Every WOTS chain runs through step 14.
            let address_type = if (1..=4).contains(&index) {
                255
            } else {
                (row[2] >> 16) & 255
            };
            if index == 1 || index == 3 {
                blocks_left = 2;
                leaf_offset = None;
            }
            if index != 0 && blocks_left == 0 && address_type == 1 {
                // Chain ends and aggregation blocks are verifier-owned constants.
                // Cross-check their bytes before committing the fixed table.
                let body: Vec<u8> = records[index..index + 10]
                    .iter()
                    .flat_map(|r| r[..16].iter().flat_map(|w| w.to_be_bytes()))
                    .collect();
                for (chain, endpoint) in endpoints.iter_mut().enumerate() {
                    if let Some(bytes) = endpoint.take() {
                        let start = 22 + chain * 16;
                        assert_eq!(&body[start..start + 16], bytes, "WOTS endpoint mismatch");
                    }
                }
                blocks_left = 10;
                leaf_offset = Some(11 + 8 * ((row[3] >> 16) & 1) as usize);
            }
            if index != 0 && blocks_left == 0 && address_type == 0 && row[5] >> 16 == 14 {
                let chain = (row[4] >> 16) as usize;
                let mut bytes = [0u8; 16];
                for (chunk, word) in bytes.chunks_exact_mut(4).zip(&row[24..28]) {
                    chunk.copy_from_slice(&word.to_be_bytes());
                }
                assert!(endpoints[chain].replace(bytes).is_none());
            }
            if index != 0 && blocks_left == 0 && address_type == 3 && row[4] >> 16 == 12 {
                fors_roots.extend(row[24..28].iter().flat_map(|w| w.to_be_bytes()));
            }
            if index != 0 && blocks_left == 0 && address_type == 4 {
                let body: Vec<_> = records[index..index + 4]
                    .iter()
                    .flat_map(|r| r[..16].iter().flat_map(|w| w.to_be_bytes()))
                    .collect();
                assert_eq!(fors_roots.len(), 14 * 16);
                assert_eq!(&body[22..246], fors_roots.as_slice());
                blocks_left = 4;
                leaf_offset = None;
            }
            let forward_state = blocks_left > 1;
            let next_offset = if blocks_left > 0 {
                blocks_left -= 1;
                if blocks_left == 0 { leaf_offset } else { None }
            } else {
                match (index, address_type) {
                    (0, _) => None,
                    (_, 0) if row[5] >> 16 < 14 => Some(11),
                    (_, 2) if row[4] >> 16 < 9 => Some(11 + 8 * ((row[5] >> 16) & 1) as usize),
                    (_, 3) if row[4] >> 16 < 12 => Some(11 + 8 * ((row[5] >> 16) & 1) as usize),
                    (_, 0 | 2 | 3) => None,
                    _ => panic!("unexpected SHA2 address type"),
                }
            };
            let mut cells = [0; 70];
            for (i, w) in row.iter().enumerate() {
                cells[2 * i] = w & 65535;
                cells[2 * i + 1] = w >> 16;
            }
            if let Some(start) = incoming {
                for half in start..start + 8 {
                    cells[half ^ 1] = 0;
                }
            }
            if incoming_state {
                cells[32..48].fill(0);
            }
            if next_offset.is_some() || forward_state {
                cells[48..64].fill(0);
            }
            cells[64] = u32::from(incoming == Some(11));
            cells[65] = u32::from(next_offset == Some(11));
            cells[66] = u32::from(incoming == Some(19));
            cells[67] = u32::from(next_offset == Some(19));
            cells[68] = u32::from(incoming_state);
            cells[69] = u32::from(forward_state);
            incoming_state = forward_state;
            fixed.push(cells);
            incoming = next_offset;
        }
        assert!(
            blocks_left == 0 && incoming.is_none() && !incoming_state,
            "incomplete WOTS chain"
        );
        fixed.resize(records.len().next_power_of_two().max(2), fixed[0]);
        Self { fixed }
    }
}
impl<T: PrimeCharacteristicRing + Send + Sync> BaseAir<T> for BoundCompression {
    fn width(&self) -> usize {
        NUM_SHA256_COLS
    }
    fn preprocessed_width(&self) -> usize {
        70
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
            70,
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
                if (11..27).contains(&(column ^ 1)) {
                    let flag = if (column ^ 1) < 19 { 64 } else { 66 };
                    builder
                        .when(AB::Expr::ONE - public[flag].into())
                        .assert_eq(word, public[column]);
                } else {
                    builder.assert_eq(word, public[column]);
                }
            }
        }
        for i in 0..8 {
            for limb in 0..2 {
                builder
                    .when(AB::Expr::ONE - public[68].into())
                    .assert_eq(row.h_in[i][limb], public[32 + 2 * i + limb]);
                let start = limb * 16;
                let bits = &row.h_out[i][start..start + 16];
                builder
                    .when(AB::Expr::ONE - public[65].into() - public[67].into() - public[69].into())
                    .assert_eq(
                        pack_bits_le::<AB::Expr, _, _>(bits.iter().copied()),
                        public[48 + 2 * i + limb],
                    );
            }
        }
        let next: &Sha256Cols<AB::Var> = main.next_slice().borrow();
        for half in 0..16 {
            let start = half % 2 * 16;
            let bits = &row.h_out[half / 2][start..start + 16];
            builder.when(public[69]).assert_eq(
                pack_bits_le::<AB::Expr, _, _>(bits.iter().copied()),
                next.h_in[half / 2][half % 2],
            );
        }
        for half in 0..8 {
            let src = (half ^ 1) % 2 * 16;
            let output = &row.h_out[half / 2][src..src + 16];
            for (offset, flag) in [(11, 65), (19, 67)] {
                let dest_half = (offset + half) ^ 1;
                let dest = dest_half % 2 * 16;
                let input = &next.w[dest_half / 2][dest..dest + 16];
                builder.when(public[flag]).assert_eq(
                    pack_bits_le::<AB::Expr, _, _>(output.iter().copied()),
                    pack_bits_le::<AB::Expr, _, _>(input.iter().copied()),
                );
            }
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
    #[cfg(feature = "slh-profile")]
    if std::env::var_os("SLH_PROVER_SPANS").is_some() {
        tracing_subscriber::fmt()
            .with_env_filter("p3_uni_stark=debug,p3_fri=info,p3_merkle_tree=debug")
            .with_span_events(tracing_subscriber::fmt::format::FmtSpan::CLOSE)
            .with_ansi(false).with_writer(std::io::stderr).init();
    }
    let started = Instant::now();
    let mut args = std::env::args().skip(1);
    let mode = args.next().expect("expected prove or verify");
    assert!(matches!(mode.as_str(), "prove" | "verify" | "verify-compact" | "prove-rounds" | "verify-rounds" | "prove-rounds-4x" | "verify-rounds-4x"));
    let proof_file = args.next().expect("expected proof file");
    let files: Vec<_> = args.collect();
    assert!(!files.is_empty() && files.len() % 4 == 0, "expected groups of statement, public key, message and signature files");
    assert!(files.len() == 4 || mode.contains("-rounds"), "batching requires the round layout");
    let mut fixed = Vec::new();
    for group in files.chunks_exact(4) {
        let pk = std::fs::read(&group[1]).unwrap();
        let msg = std::fs::read(&group[2]).unwrap();
        let sig = std::fs::read(&group[3]).unwrap();
        let statement = if mode == "verify-compact" || mode.starts_with("verify-rounds") {
            let outputs = account_binding::compact_outputs(&std::fs::read(&group[0]).unwrap());
            account_binding::reconstruct(&outputs, &pk, &msg, &sig)
        } else {
            let records = read_records(io::BufReader::new(std::fs::File::open(&group[0]).unwrap()));
            account_binding::bind(&records, &pk, &msg, &sig);
            records
        };
        let mut table = BoundCompression::layer(&statement).fixed;
        // Each wallet ends at its own public root with no outgoing link.
        // Only the combined table receives power-of-two padding.
        table.truncate(statement.len());
        fixed.append(&mut table);
    }
    let count = fixed.len();
    let height = count.next_power_of_two().max(2);
    fixed.resize(height, fixed[0]);
    let air = BoundCompression { fixed };

    type Challenge = BinomialExtensionField<F, 4>;
    #[cfg(not(feature = "blake3-mmcs"))]
    let hash = PaddingFreeSponge::<KeccakF, 25, 17, 4>::new(KeccakF {});
    #[cfg(not(feature = "blake3-mmcs"))]
    let mmcs =
        MerkleTreeMmcs::<[F; p3_keccak::VECTOR_LEN], [u64; p3_keccak::VECTOR_LEN], _, _, 2, 4>::new(
            SerializingHasher::new(hash),
            CompressionFunctionFromHasher::new(hash),
            3,
        );
    #[cfg(feature = "blake3-mmcs")]
    let mmcs = MerkleTreeMmcs::<F, u8, _, _, 2, 32>::new(
        SerializingHasher::new(p3_blake3::Blake3),
        CompressionFunctionFromHasher::new(p3_blake3::Blake3), 3,
    );
    let mut fri = FriParameters::new_benchmark(ExtensionMmcs::<F, Challenge, _>::new(mmcs.clone()));
    // Compare committing four evaluations per trace row with the standard two.
    if mode.ends_with("-4x") {
        fri.log_blowup = 2;
    }
    let blowup = fri.log_blowup;
    let challenger = SerializingChallenger32::<F, HashChallenger<u8, _, 32>>::from_hasher(
        vec![],
        Keccak256Hash {},
    );
    let config = StarkConfig::new(
        TwoAdicFriPcs::new(p3_dft::Radix2DFTSmallBatch::default(), mmcs, fri),
        challenger,
    );
    if mode.contains("-rounds") {
        let air = round_rows::BoundRounds(air);
        let bits = height.ilog2() as usize + 2;
        let setup_start = Instant::now();
        let (data, vk) = setup_preprocessed(&config,&air,bits).unwrap().unwrap();
        let setup_time = setup_start.elapsed();
        if mode.starts_with("prove-rounds") {
            let records = read_records(io::stdin().lock());
            assert_eq!(records.len(), count);
            let generation = Instant::now();
            let trace = round_rows::generate::<F>(&records);
            println!("rounds_generation={:?}",generation.elapsed());
            let begin = Instant::now();
            let proof = prove_with_preprocessed(&config,&air,trace,&[],Some(&data)).unwrap();
            println!("rounds_prove={:?}",begin.elapsed());
            std::fs::write(&proof_file,postcard::to_allocvec(&proof).unwrap()).unwrap();
        }
        let read_start = Instant::now();
        let encoded = std::fs::read(proof_file).unwrap();
        let read_time = read_start.elapsed();
        let decode_start = Instant::now();
        let (proof,tail) = postcard::take_from_bytes(&encoded).unwrap();
        assert!(tail.is_empty());
        let decode_time = decode_start.elapsed();
        let verify_start = Instant::now();
        verify_with_preprocessed(&config,&air,&proof,&[],Some(&vk)).unwrap();
        let verify_time = verify_start.elapsed();
        if std::env::var_os("SLH_VERIFY_TIMINGS").is_some() {
            println!("binding_config_us={} setup_us={} read_us={} decode_us={} verify_us={}",
                setup_start.duration_since(started).as_micros(), setup_time.as_micros(),
                read_time.as_micros(), decode_time.as_micros(), verify_time.as_micros());
        }
        println!("rounds_bytes={} total={:?}",encoded.len(),started.elapsed());
        if std::env::var_os("SLH_PROOF_SIZE_PROFILE").is_some() {
            for (batch, opening) in proof.opening_proof.input_openings.iter().enumerate() {
                println!("batch={batch} queries={} row_bytes={} authentication_bytes={}",
                    opening.opened_values.len(),
                    postcard::to_allocvec(&opening.opened_values).unwrap().len(),
                    postcard::to_allocvec(&opening.opening_proof).unwrap().len());
            }
        }
        return;
    }
    let begin = Instant::now();
    let bits = height.ilog2() as usize;
    let (data, vk) = setup_preprocessed(&config, &air, bits).unwrap().unwrap();
    let setup = begin.elapsed();
    if mode != "prove" {
        let encoded = std::fs::read(proof_file).unwrap();
        let (proof, tail) = postcard::take_from_bytes(&encoded).unwrap();
        assert!(tail.is_empty(), "trailing proof bytes");
        verify_with_preprocessed(&config, &air, &proof, &[], Some(&vk)).unwrap();
        println!(
            "proof_bytes={} verifier_total={:?}",
            encoded.len(),
            started.elapsed()
        );
        if std::env::var_os("SLH_PROOF_SIZE_PROFILE").is_some() {
            let queries = &proof.opening_proof.input_openings;
            let trace_rows = &queries[0].opened_values;
            let mut distinct_columns = std::collections::HashSet::new();
            let mut constant_columns = 0;
            for column in 0..NUM_SHA256_COLS {
                let values: Vec<_> = trace_rows.iter().map(|row| row[0][column]).collect();
                if values.iter().all(|&v| v == values[0]) {
                    constant_columns += 1;
                }
                distinct_columns.insert(values);
            }
            println!("queried_trace_columns={} distinct_columns={} constant_columns={}",
                NUM_SHA256_COLS, distinct_columns.len(), constant_columns);
            for (batch, opening) in queries.iter().enumerate() {
                println!("batch={batch} queries={} row_bytes={} authentication_bytes={}",
                    opening.opened_values.len(),
                    postcard::to_allocvec(&opening.opened_values).unwrap().len(),
                    postcard::to_allocvec(&opening.opening_proof).unwrap().len());
            }
            println!("out_of_domain_bytes={} fri_input_bytes={} commit_phase_opening_bytes={}",
                postcard::to_allocvec(&proof.opened_values).unwrap().len(),
                postcard::to_allocvec(queries).unwrap().len(),
                postcard::to_allocvec(&proof.opening_proof.commit_phase_openings).unwrap().len());
        }
        return;
    }
    let mut records = read_records(io::stdin().lock());
    assert_eq!(records.len(), count);
    records.resize(height, records[0]);
    let generation = Instant::now();
    let trace = generate_trace_rows::<F>(
        records
            .iter()
            .map(|row| row[..24].try_into().unwrap())
            .collect(),
        blowup,
    );
    assert_eq!(trace.values.len(), height * NUM_SHA256_COLS);
    let generation = generation.elapsed();
    if std::env::var_os("SLH_CHECK_ROUND_ROWS").is_some() {
        round_rows::check(&trace.values);
    }

    let begin = Instant::now();
    let proof = prove_with_preprocessed(&config, &air, trace, &[], Some(&data)).unwrap();
    let proved = begin.elapsed();
    std::fs::write(proof_file, postcard::to_allocvec(&proof).unwrap()).unwrap();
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
        .position(|row| row[64] == 1 && row[65] == 1 && (row[5] & 255) == 0)
        .unwrap();
    let path_right = air.fixed.iter().position(|row| row[66] == 1).unwrap();
    let path_left = records
        .iter()
        .zip(&air.fixed)
        .position(|(record, row)| (record[2] >> 16) & 255 == 2 && row[64] == 1)
        .unwrap();
    let chained_state = air.fixed.iter().position(|row| row[68] == 1).unwrap();
    let fors_child = air
        .fixed
        .iter()
        .position(|row| (row[5] & 255) == 3 && row[64] == 1)
        .unwrap();
    for (row, word) in [
        (fors_child, 6),
        (interior, 6),
        (path_left, 6),
        (path_right, 10),
        (chained_state, 16),
    ] {
        records[row][word] ^= 1;
        let invalid = generate_trace_rows::<F>(
            records
                .iter()
                .map(|row| row[..24].try_into().unwrap())
                .collect(),
            0,
        );
        if let Ok(invalid_proof) = prove_with_preprocessed(&config, &air, invalid, &[], Some(&data))
        {
            assert!(
                verify_with_preprocessed(&config, &air, &invalid_proof, &[], Some(&vk)).is_err()
            );
        }
        records[row][word] ^= 1;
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
