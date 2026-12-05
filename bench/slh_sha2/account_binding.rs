// Validate the schedule and externally supplied bytes before committing the table.
// Intermediate hash outputs are checked by BoundCompression's SHA and link constraints.
type Record = [u32; 32];
fn bytes(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|w| w.to_be_bytes()).collect()
}
fn address(layer: u8, tree: u64, kind: u8, leaf: u32, height: u32, index: u32) -> Vec<u8> {
    let mut addr = vec![layer];
    addr.extend(tree.to_be_bytes());
    addr.push(kind);
    for w in [leaf, height, index] {
        addr.extend(w.to_be_bytes());
    }
    addr
}
fn padded(body: &[u8], prefix: usize) -> Vec<u8> {
    let mut b = body.to_vec();
    b.push(128);
    b.resize((b.len() + 8).next_multiple_of(64) - 8, 0);
    b.extend((((prefix + body.len()) * 8) as u64).to_be_bytes());
    b
}
struct Rows<'a> {
    outputs: &'a [[u8; 32]],
    records: Vec<Record>,
}
impl<'a> Rows<'a> {
    fn take(&mut self, block: &[u8], state: &[u8]) -> &'a [u8] {
        let output = &self.outputs[self.records.len()];
        let mut row = [0; 32];
        for (word, bytes) in row.iter_mut().zip(
            block
                .chunks_exact(4)
                .chain(state.chunks_exact(4))
                .chain(output.chunks_exact(4)),
        ) {
            *word = u32::from_be_bytes(bytes.try_into().unwrap());
        }
        self.records.push(row);
        output
    }
    fn hash(&mut self, body: &[u8], prefix: usize, state: &[u8]) -> &'a [u8] {
        let mut out: &[u8] = &[];
        for (i, block) in padded(body, prefix).chunks_exact(64).enumerate() {
            out = self.take(block, if i == 0 { state } else { &[0; 32] });
        }
        out
    }
}
pub fn reconstruct(
    outputs: &[[u8; 32]],
    pk: &[u8],
    message: &[u8],
    signature: &[u8],
) -> Vec<Record> {
    assert_eq!((pk.len(), message.len(), signature.len()), (32, 32, 7856));
    let mut sig = signature.chunks_exact(16);
    let mut tab = Rows {
        outputs,
        records: Vec::with_capacity(outputs.len()),
    };
    let iv = bytes(&[
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ]);
    let seed = &pk[..16];
    let r = sig.next().unwrap();
    let state = tab.take(&[seed, &[0; 48]].concat(), &iv);
    let inner = tab.hash(&[r, pk, &[0, 0], message].concat(), 0, &iv);
    let digest = tab.hash(&[r, seed, inner, &[0; 4]].concat(), 0, &iv);
    let mut tree = u64::from_be_bytes(digest[20..28].try_into().unwrap()) & ((1 << 54) - 1);
    let mut leaf = u16::from_be_bytes(digest[28..30].try_into().unwrap()) as u32 & 511;
    let mut roots = address(0, tree, 4, leaf, 0, 0);
    for t in 0..14 {
        let pos = 12 * t / 8;
        let bits = u16::from_be_bytes(digest[pos..pos + 2].try_into().unwrap());
        let mut idx =
            (4096 * t) as u32 + u32::from((bits >> (if t % 2 == 0 { 4 } else { 0 })) & 4095);
        let mut body = address(0, tree, 3, leaf, 0, idx);
        body.extend(sig.next().unwrap());
        let mut output = tab.hash(&body, 64, state);
        for h in 1..=12 {
            let sibling = sig.next().unwrap();
            let mut body = address(0, tree, 3, leaf, h, idx / 2);
            if idx % 2 == 1 {
                body.extend(sibling);
                body.extend([0; 16]);
            } else {
                body.extend([0; 16]);
                body.extend(sibling);
            }
            output = tab.hash(&body, 64, state);
            idx /= 2;
        }
        roots.extend(&output[..16]);
    }
    let mut msg = tab.hash(&roots, 64, state);
    for layer in 0..7 {
        let mut digits: Vec<_> = msg[..16].iter().flat_map(|b| [b >> 4, b & 15]).collect();
        let sum: u16 = digits.iter().map(|d| u16::from(15 - d)).sum();
        digits.extend([(sum >> 8) as u8, ((sum >> 4) & 15) as u8, (sum & 15) as u8]);
        let mut endpoints = address(layer, tree, 1, leaf, 0, 0);
        for (chain, digit) in digits.into_iter().enumerate() {
            let start = sig.next().unwrap();
            let mut end = start;
            if digit < 15 {
                // The linked SHA rows supply the previous output after the first step.
                // Only the step byte changes in the 22-byte compressed address.
                let mut block = [0u8; 64];
                block[..22].copy_from_slice(&address(layer, tree, 0, leaf, chain as u32, 0));
                block[22..38].copy_from_slice(start);
                block[38] = 0x80;
                block[56..].copy_from_slice(&816u64.to_be_bytes());
                block[21] = digit;
                end = tab.take(&block, state);
                block[22..38].fill(0);
                for step in digit + 1..15 {
                    block[21] = step;
                    end = tab.take(&block, state);
                }
            }
            endpoints.extend(&end[..16]);
        }
        tab.hash(&endpoints, 64, state);
        for h in 1..=9 {
            let sibling = sig.next().unwrap();
            let mut body = address(layer, tree, 2, 0, h, leaf / 2);
            if leaf % 2 == 1 {
                body.extend(sibling);
                body.extend([0; 16]);
            } else {
                body.extend([0; 16]);
                body.extend(sibling);
            }
            msg = tab.hash(&body, 64, state);
            leaf /= 2;
        }
        leaf = (tree & 511) as u32;
        tree >>= 9;
    }
    assert_eq!(&msg[..16], &pk[16..]);
    assert!(sig.next().is_none());
    assert_eq!(tab.records.len(), outputs.len());
    tab.records
}

pub fn bind(records: &[Record], pk: &[u8], message: &[u8], signature: &[u8]) {
    let outputs: Vec<_> = records
        .iter()
        .map(|r| bytes(&r[24..]).try_into().unwrap())
        .collect();
    assert!(
        reconstruct(&outputs, pk, message, signature) == records,
        "statement mismatch"
    );
}

// Big-endian row count followed by increasing (u16 row, 32-byte output) pairs.
// All omitted outputs are zero. A SHA2-128s schedule has 324 fixed blocks and
// at most 15 rounds in each of 35 chains in each of seven layers.
pub fn compact_outputs(data: &[u8]) -> Vec<[u8; 32]> {
    let (header, entries) = data.split_at(2);
    let count = u16::from_be_bytes(header.try_into().unwrap()) as usize;
    assert!((324..=324 + 7 * 35 * 15).contains(&count));
    assert_eq!(entries.len() % 34, 0);
    let mut outputs = vec![[0; 32]; count];
    let mut previous = None;
    for entry in entries.chunks_exact(34) {
        let index = u16::from_be_bytes(entry[..2].try_into().unwrap()) as usize;
        assert!(previous.is_none_or(|p| p < index) && index < count);
        assert!(entry[2..].iter().any(|&b| b != 0));
        outputs[index].copy_from_slice(&entry[2..]);
        previous = Some(index);
    }
    outputs
}
