//! Reads encoded changes strictly.
//!
//! automerge's `load_incremental` applies the changes before any damage and says nothing about the rest, and
//! `Change::try_from` doesn't check a change's checksum. This reads one chunk at a time, so that the caller knows
//! whether all of the data was good.

use automerge as am;

const MAGIC: [u8; 4] = [0x85, 0x6f, 0x4a, 0x83];
const CHECKSUM_LENGTH: usize = 4;
const DOCUMENT: u8 = 0;

/// Decodes the changes in `data`, a series of changes and saved documents.
///
/// If some of it is damaged, returns the changes before the damage with the error.
pub(crate) fn decode(
    mut data: &[u8],
    encoding: am::TextEncoding,
) -> (Vec<am::Change>, Option<am::AutomergeError>) {
    let mut changes = Vec::new();
    while !data.is_empty() {
        // Without a readable header, automerge gets everything that's left, to say what's wrong with it.
        let (chunk, rest) = data.split_at(chunk_length(data).unwrap_or(data.len()));
        match decode_chunk(chunk, encoding) {
            Ok(decoded) => changes.extend(decoded),
            Err(error) => return (changes, Some(error)),
        }
        data = rest;
    }
    (changes, None)
}

/// Decodes one chunk, after checking its checksum.
fn decode_chunk(
    chunk: &[u8],
    encoding: am::TextEncoding,
) -> Result<Vec<am::Change>, am::AutomergeError> {
    if chunk.get(MAGIC.len() + CHECKSUM_LENGTH) == Some(&DOCUMENT) {
        let options = am::LoadOptions::new().text_encoding(encoding);
        return Ok(am::Automerge::load_with_options(chunk, options)?.get_changes(&[]));
    }
    Ok(am::LoadedGroup::try_from(chunk)?.changes().to_vec())
}

/// The length of the chunk at the start of `data`, with its header, or `None` if `data` doesn't hold all of it.
///
/// A chunk is the magic bytes, a checksum, a type, the length of its contents in LEB128, and the contents.
fn chunk_length(data: &[u8]) -> Option<usize> {
    if !data.starts_with(&MAGIC) {
        return None;
    }
    let mut position = MAGIC.len() + CHECKSUM_LENGTH + 1;
    let mut contents: u64 = 0;
    for shift in (0..u64::BITS).step_by(7) {
        let byte = *data.get(position)?;
        position += 1;
        contents |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            let end = position.checked_add(usize::try_from(contents).ok()?)?;
            return (end <= data.len()).then_some(end);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use am::transaction::Transactable;

    const ENCODING: am::TextEncoding = am::TextEncoding::UnicodeCodePoint;

    /// Three changes. The second is long enough for automerge to compress it.
    fn three_changes() -> Vec<Vec<u8>> {
        let mut doc = am::AutoCommit::new();
        for value in ["one".to_string(), "two".repeat(1000), "three".to_string()] {
            doc.put(am::ROOT, "key", value).unwrap();
            doc.commit();
        }
        doc.get_changes(&[])
            .into_iter()
            .map(|mut change| change.bytes().into_owned())
            .collect()
    }

    #[test]
    fn reads_changes_and_documents() {
        let changes = three_changes();
        let (decoded, error) = decode(&changes.concat(), ENCODING);
        assert!(error.is_none());
        assert_eq!(decoded.len(), 3);

        let mut doc = am::AutoCommit::load(&changes[..2].concat()).unwrap();
        let (decoded, error) = decode(&[doc.save(), changes[2].clone()].concat(), ENCODING);
        assert!(error.is_none());
        assert_eq!(decoded.len(), 3);
    }

    #[test]
    fn any_damaged_byte_is_an_error_after_the_changes_before_it() {
        let changes = three_changes();
        let start = changes[0].len();
        for index in 0..changes[1].len() {
            let mut data = changes.concat();
            data[start + index] ^= 1;
            let (decoded, error) = decode(&data, ENCODING);
            assert!(error.is_some(), "byte {index}");
            // A compressed change whose length is off by one can still decompress to exactly the change that was sent.
            // Its checksum covers the decompressed bytes, so it's good, and the error is about what follows.
            assert!(matches!(decoded.len(), 1 | 2), "byte {index}");
            for (change, sent) in decoded.iter().zip(&changes) {
                let sent = am::Change::try_from(sent.as_slice()).unwrap();
                assert_eq!(change.hash(), sent.hash(), "byte {index}");
            }
        }
    }

    #[test]
    fn data_cut_short_anywhere_is_an_error() {
        let data = three_changes()[..2].concat();
        let whole = three_changes()[0].len();
        for length in (1..data.len()).filter(|length| *length != whole) {
            let (_, error) = decode(&data[..length], ENCODING);
            assert!(error.is_some(), "{length} bytes");
        }
    }

    #[test]
    fn an_enormous_length_is_an_error() {
        let mut data = MAGIC.to_vec();
        data.extend([0, 0, 0, 0, 1]);
        data.extend([0xff; 9]);
        data.push(0x01);
        assert!(decode(&data, ENCODING).1.is_some());
    }
}
