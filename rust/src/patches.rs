use automerge::{self as am, ReadDoc};
use unicode_segmentation::UnicodeSegmentation;

use crate::{
    mark::{Mark, MarkValue},
    obj_id::ObjId,
    path::{PathElement, Prop},
    value::Value,
};

pub struct Patch {
    pub path: Vec<PathElement>,
    pub action: PatchAction,
}

impl Patch {
    /// Converts a patch. The core flags a new value that conflicts with others, and has a separate patch for a value
    /// that stays the same and gains a conflict. This reports a conflict the same way in both cases.
    pub(crate) fn from_core(
        p: am::Patch,
        doc: &am::AutoCommit,
        after: &[am::ChangeHash],
    ) -> Vec<Self> {
        let conflicts: Vec<am::Prop> = match &p.action {
            am::PatchAction::PutMap {
                key,
                conflict: true,
                ..
            } => vec![key.as_str().into()],
            am::PatchAction::PutSeq {
                index,
                conflict: true,
                ..
            } => vec![(*index).into()],
            am::PatchAction::Insert { index, values } => values
                .into_iter()
                .enumerate()
                .filter(|(_, (_, _, conflict))| *conflict)
                .map(|(offset, _)| (index + offset).into())
                .collect(),
            _ => Vec::new(),
        };
        let action = PatchAction::from_am(p.obj.clone(), p.action, doc, after);
        let mut patches = vec![Patch {
            path: convert_path(p.path.clone()),
            action,
        }];
        patches.extend(conflicts.into_iter().map(|prop| Patch {
            path: convert_path(p.path.clone()),
            action: PatchAction::Conflict {
                obj: p.obj.clone().into(),
                prop: prop.into(),
            },
        }));
        patches
    }
}

pub enum PatchAction {
    Put {
        obj: ObjId,
        prop: Prop,
        value: Value,
    },
    Insert {
        obj: ObjId,
        index: u64,
        values: Vec<Value>,
    },
    SpliceText {
        obj: ObjId,
        index: u64,
        value: String,
        /// The length of `value` in the document's text encoding, or 0 if it has fewer than two marks.
        length: u64,
        marks: Vec<MarkValue>,
    },
    Increment {
        obj: ObjId,
        prop: Prop,
        value: i64,
    },
    Conflict {
        obj: ObjId,
        prop: Prop,
    },
    DeleteMap {
        obj: ObjId,
        key: String,
    },
    DeleteSeq {
        obj: ObjId,
        index: u64,
        length: u64,
    },
    Marks {
        obj: ObjId,
        marks: Vec<Mark>,
    },
}

impl PatchAction {
    fn from_am(
        obj: am::ObjId,
        am_action: am::PatchAction,
        doc: &am::AutoCommit,
        after: &[am::ChangeHash],
    ) -> PatchAction {
        match am_action {
            am::PatchAction::PutMap { key, value, .. } => PatchAction::Put {
                obj: obj.into(),
                prop: Prop::Key { value: key },
                value: value.into(),
            },
            am::PatchAction::PutSeq { index, value, .. } => PatchAction::Put {
                obj: obj.into(),
                prop: Prop::Index {
                    value: index as u64,
                },
                value: value.into(),
            },
            am::PatchAction::Insert { index, values } => PatchAction::Insert {
                obj: obj.into(),
                index: index as u64,
                values: values
                    .into_iter()
                    .map(|(v, id, _conflict)| Value::from((v.clone(), id.clone())))
                    .collect(),
            },
            am::PatchAction::SpliceText {
                index,
                value,
                marks,
            } => {
                let value = value.make_string();
                let marks = marks.as_ref().map(MarkValue::list).unwrap_or_default();
                // Only text with several marks needs its length, and adding it up can be slow.
                let length = if marks.len() > 1 {
                    inserted_length(doc, &obj, index, &value, after)
                } else {
                    0
                };
                PatchAction::SpliceText {
                    obj: obj.into(),
                    index: index as u64,
                    length: length as u64,
                    value,
                    marks,
                }
            }
            am::PatchAction::Increment { prop, value } => PatchAction::Increment {
                obj: obj.into(),
                prop: prop.into(),
                value,
            },
            am::PatchAction::Conflict { prop } => PatchAction::Conflict {
                prop: prop.into(),
                obj: obj.into(),
            },
            am::PatchAction::DeleteMap { key } => PatchAction::DeleteMap {
                obj: obj.into(),
                key,
            },
            am::PatchAction::DeleteSeq { index, length } => PatchAction::DeleteSeq {
                obj: obj.into(),
                index: index as u64,
                length: length as u64,
            },
            am::PatchAction::Mark { marks } => PatchAction::Marks {
                obj: obj.into(),
                marks: marks.into_iter().map(|m| Mark::from(&m)).collect(),
            },
        }
    }
}

/// The length of the text that a patch inserts at `index`, in the document's text encoding.
///
/// Graphemes can't be counted in the whole text. A letter and its accent count as two if they were written as two
/// elements, so this adds up the elements. Patches go through a text from its start, so `index` is also the text's
/// position in the version at `after`.
fn inserted_length(
    doc: &am::AutoCommit,
    obj: &am::ObjId,
    index: usize,
    text: &str,
    after: &[am::ChangeHash],
) -> usize {
    match doc.text_encoding() {
        am::TextEncoding::UnicodeCodePoint => text.chars().count(),
        am::TextEncoding::Utf8CodeUnit => text.len(),
        am::TextEncoding::Utf16CodeUnit => text.encode_utf16().count(),
        am::TextEncoding::GraphemeCluster => {
            let (mut length, mut rest) = (0, text);
            while !rest.is_empty() {
                let element = doc.get_at(obj, index + length, after).ok().flatten();
                let next = element
                    .as_ref()
                    .and_then(|(value, _)| value.to_str())
                    .filter(|element| !element.is_empty())
                    .and_then(|element| Some((element, rest.strip_prefix(element)?)));
                let Some((element, remaining)) = next else {
                    return length + rest.graphemes(true).count();
                };
                length += element.graphemes(true).count();
                rest = remaining;
            }
            length
        }
    }
}

fn convert_path(p: Vec<(am::ObjId, am::Prop)>) -> Vec<PathElement> {
    p.into_iter()
        .map(|(obj, prop)| PathElement {
            obj: obj.into(),
            prop: prop.into(),
        })
        .collect()
}
