//! Works around <https://github.com/automerge/automerge/issues/1840>, which is in core 0.13.0.
//!
//! The core's `update_spans` compares text by grapheme, but deletes only one element for each
//! grapheme it removes. When a grapheme has several code points, such as a flag, part of it stays
//! behind and later changes land in the wrong place. Remove this file once core has the fix.

use automerge::{
    iter::Span, marks::UpdateSpansConfig, transaction::Transactable, AutoCommit, AutomergeError,
    ObjId, ReadDoc,
};
use unicode_segmentation::UnicodeSegmentation;

/// The character that stands for a block marker in the text of a text object.
const MARKER: char = '\u{fffc}';

/// A text object's code points, with `None` for each block marker.
fn contents<'a>(spans: impl IntoIterator<Item = &'a Span>) -> Vec<Option<char>> {
    let mut contents = Vec::new();
    for span in spans {
        match span {
            Span::Text { text, .. } => contents.extend(text.chars().map(Some)),
            Span::Block(_) => contents.push(None),
        }
    }
    contents
}

fn current(doc: &AutoCommit, obj: &ObjId) -> Result<Vec<Option<char>>, AutomergeError> {
    Ok(contents(&doc.spans(obj)?.collect::<Vec<_>>()))
}

fn has_long_grapheme(contents: &[Option<char>]) -> bool {
    let text: String = contents.iter().map(|c| c.unwrap_or(MARKER)).collect();
    let found = text.graphemes(true).any(|g| g.chars().nth(1).is_some());
    found
}

pub(crate) fn update_spans(
    doc: &mut AutoCommit,
    obj: &ObjId,
    config: UpdateSpansConfig,
    spans: Vec<Span>,
) -> Result<(), AutomergeError> {
    let target = contents(&spans);
    let before = current(doc, obj)?;
    if !has_long_grapheme(&before) {
        return doc.update_spans(obj, config, spans);
    }

    // update_text deletes whole graphemes, so let it change the characters. It can't create block
    // markers, so give it only as many as there are.
    let mut markers = before.iter().filter(|c| c.is_none()).count();
    let mut text = String::new();
    for c in &target {
        match c {
            Some(c) => text.push(*c),
            None if markers > 0 => {
                markers -= 1;
                text.push(MARKER);
            }
            None => {}
        }
    }
    doc.update_text(obj, text)?;

    // That leaves blocks and marks. Moving a block, or ending a mark inside a grapheme, can still make
    // the core delete one, and even fail with an index out of bounds. What it left behind is shorter,
    // so try again.
    for _ in 0..3 {
        let updated = doc.update_spans(obj, config.clone(), spans.clone());
        if updated.is_ok() && current(doc, obj)? == target {
            return Ok(());
        }
    }

    // With nothing to delete, the core can't go wrong.
    let length = doc.length(obj);
    doc.splice_text(obj, 0, length as isize, "")?;
    doc.update_spans(obj, config, spans)
}

#[cfg(test)]
mod tests {
    use super::*;
    use automerge::{hydrate, marks::ExpandMark, ObjType, ScalarValue, TextEncoding, ROOT};
    use std::{collections::HashMap, sync::Arc};

    const CHARACTERS: [&str; 15] = [
        "🇬🇧",
        "👩‍💻",
        "👍🏽",
        "❤️",
        "e\u{301}",
        "\r\n",
        "🌊",
        "a",
        "b",
        " ",
        // Parts of the others, so that marks can end inside them.
        "🇬",
        "🇧",
        "🏽",
        "\u{301}",
        "\u{200d}",
    ];

    fn config() -> UpdateSpansConfig {
        UpdateSpansConfig::default().with_default_expand(ExpandMark::Both)
    }

    fn text(text: &str, bold: bool) -> Span {
        let marks = bold.then(|| {
            let marks = [("bold".to_owned(), ScalarValue::Boolean(true))];
            Arc::new(marks.into_iter().collect())
        });
        let text = text.to_owned();
        Span::Text { text, marks }
    }

    fn block(kind: &str) -> Span {
        Span::Block(HashMap::from([("type", hydrate::Value::from(kind))]).into())
    }

    fn document(encoding: TextEncoding, spans: &[Span]) -> (AutoCommit, ObjId) {
        let mut doc = AutoCommit::new_with_encoding(encoding);
        let obj = doc.put_object(ROOT, "text", ObjType::Text).unwrap();
        doc.update_spans(&obj, config(), spans.to_vec()).unwrap();
        doc.commit();
        (doc, obj)
    }

    /// One entry per code point or block, so that how text is split into spans doesn't matter.
    fn formatted(spans: impl IntoIterator<Item = Span>) -> Vec<String> {
        let mut out = Vec::new();
        for span in spans {
            match span {
                Span::Block(block) => out.push(format!("{:?}", block.get("type"))),
                Span::Text { text, marks } => {
                    let bold = marks
                        .is_some_and(|m| m.iter().any(|(_, value)| *value != ScalarValue::Null));
                    out.extend(text.chars().map(|c| format!("{c:?} {bold}")));
                }
            }
        }
        out
    }

    #[test]
    fn removes_whole_graphemes() {
        for encoding in [
            TextEncoding::UnicodeCodePoint,
            TextEncoding::Utf8CodeUnit,
            TextEncoding::Utf16CodeUnit,
            TextEncoding::GraphemeCluster,
        ] {
            for (old, new) in [
                ("I ❤️ tea", "I like tea"),
                ("Go 🇬🇧 now", "Go 🇫🇷 now"),
                ("ok 👍🏽", "ok 👍🏿"),
                ("cafe\u{301}", "cafe"),
                ("🇬🇧 one two three", "one two four"),
            ] {
                let (mut doc, obj) = document(encoding, &[text(old, false)]);
                update_spans(&mut doc, &obj, config(), vec![text(new, false)]).unwrap();
                assert_eq!(doc.text(&obj).unwrap(), new);
            }
        }
    }

    #[test]
    fn keeps_a_grapheme_that_a_mark_ends_inside() {
        let (mut doc, obj) = document(TextEncoding::UnicodeCodePoint, &[text("x🇬🇧y", false)]);
        let new = vec![text("x🇬", true), text("🇧y", false)];
        update_spans(&mut doc, &obj, config(), new.clone()).unwrap();
        assert_eq!(formatted(doc.spans(&obj).unwrap()), formatted(new));
    }

    #[test]
    fn tells_a_block_marker_from_the_same_character_in_text() {
        let old = [block("a"), text("🇬🇧\u{fffc}x", false), block("b")];
        let new = vec![text("\u{fffc}x", false), block("b"), text("🇬🇧", true)];
        let (mut doc, obj) = document(TextEncoding::UnicodeCodePoint, &old);
        update_spans(&mut doc, &obj, config(), new.clone()).unwrap();
        assert_eq!(formatted(doc.spans(&obj).unwrap()), formatted(new));
    }

    #[test]
    fn leaves_other_updates_to_the_core() {
        let long = [block("a"), text("é 🇬🇧 one", false)];
        let simple = [block("a"), text("é 🌊 one", false)];
        for (old, new) in [
            (&long, vec![block("b"), text("é 🇬🇧 one", true)]),
            (&simple, vec![text("é one 🇬🇧", true), block("a")]),
        ] {
            let (mut ours, obj) = document(TextEncoding::UnicodeCodePoint, old);
            let mut core = ours.clone();
            update_spans(&mut ours, &obj, config(), new.clone()).unwrap();
            core.update_spans(&obj, config(), new).unwrap();
            let changes = |doc: &mut AutoCommit| {
                doc.commit_with(automerge::transaction::CommitOptions::default().with_time(0));
                doc.get_heads()
            };
            assert_eq!(changes(&mut ours), changes(&mut core));
        }
    }

    #[test]
    fn writes_any_spans_over_any_others() {
        let mut state = 7_u32;
        let mut below = |n: u32| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            ((u64::from(state) * u64::from(n)) >> 32) as usize
        };
        let mut random = |mut spans: Vec<Span>| {
            for _ in 0..=below(3) {
                let at = below(spans.len() as u32 + 1);
                let mut run = String::new();
                for _ in 0..=below(4) {
                    run += CHARACTERS[below(CHARACTERS.len() as u32)];
                }
                match below(4) {
                    0 if at < spans.len() => drop(spans.remove(at)),
                    1 => spans.insert(at, block(["p", "h", "li"][below(3)])),
                    2 if at < spans.len() => spans[at] = text(&run, below(2) == 0),
                    _ => spans.insert(at, text(&run, below(2) == 0)),
                }
            }
            spans
        };
        for _ in 0..3000 {
            let old = random(Vec::new());
            let old = random(old);
            let new = random(old.clone());
            let (mut doc, obj) = document(TextEncoding::UnicodeCodePoint, &old);
            update_spans(&mut doc, &obj, config(), new.clone()).unwrap();
            assert_eq!(
                formatted(doc.spans(&obj).unwrap()),
                formatted(new.clone()),
                "from {old:?} to {new:?}"
            );
        }
    }
}
