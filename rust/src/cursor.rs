use automerge as am;

pub struct Cursor(Vec<u8>);

pub enum Position {
    Cursor { position: Cursor },
    Index { position: u64 },
}

/// Where a cursor goes when the element it refers to is deleted. Mirrors `automerge::MoveCursor`.
pub enum MoveCursor {
    Before,
    After,
}

impl From<MoveCursor> for am::MoveCursor {
    fn from(value: MoveCursor) -> Self {
        match value {
            MoveCursor::Before => am::MoveCursor::Before,
            MoveCursor::After => am::MoveCursor::After,
        }
    }
}

impl From<Cursor> for am::Cursor {
    fn from(value: Cursor) -> Self {
        // Can't fail: Swift's Cursor hides its bytes, which only ever come from a valid automerge cursor
        // that this library converted, including the ones it reads with `cursor_from_string`.
        am::Cursor::try_from(value.0).unwrap()
    }
}

impl From<am::Cursor> for Cursor {
    fn from(value: am::Cursor) -> Self {
        Cursor(value.to_bytes())
    }
}

/// Writes a cursor in Automerge's own form, which the Rust and JavaScript libraries also read: `s` for the
/// start, `e` for the end, or `counter@actor`, with a leading `-` if it moves before.
pub fn cursor_to_string(cursor: Cursor) -> String {
    am::Cursor::from(cursor).to_string()
}

/// Reads what `cursor_to_string` writes, or returns `None` if the string isn't a cursor. The core also reads other
/// spellings of the same cursor, such as `06@AA` for `6@aa`, and so does this.
pub fn cursor_from_string(string: String) -> Option<Cursor> {
    // The string can come from anywhere, and the core panics on two kinds of invalid cursor. It slices the
    // first byte, which has to be a whole character. And it stores counters in 32 bits, so it panics when it
    // looks up a larger one.
    if string.is_empty() || !string.is_ascii() {
        return None;
    }
    if let Some((id, _)) = string.split_once('@') {
        id.strip_prefix('-').unwrap_or(id).parse::<u32>().ok()?;
    }
    am::Cursor::try_from(string).ok().map(Cursor::from)
}

uniffi::custom_newtype!(Cursor, Vec<u8>);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn valid_cursors_survive_a_round_trip() {
        for string in ["s", "e", "6@aa", "-6@aa", "4294967295@00ff"] {
            let cursor = cursor_from_string(string.to_string()).expect(string);
            assert_eq!(cursor_to_string(cursor), string);
        }
    }

    #[test]
    fn invalid_cursors_are_refused_without_a_panic() {
        for string in [
            "",
            "x",
            "-",
            "@",
            "6",
            "6@a",
            "6@zz",
            "@aa",
            "-@aa",
            "--6@aa",
            "é",
            "é6@aa",
            "6@é",
            " 6@aa",
            "6@aa ",
            "4294967296@aa",
            "-18446744073709551615@aa",
            "18446744073709551616@aa",
        ] {
            assert!(cursor_from_string(string.to_string()).is_none(), "{string}");
        }
    }
}
