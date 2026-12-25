use std::collections::HashMap;

use automerge as am;

use crate::ScalarValue;

/// A value read from or written to a document as a whole tree, such as a block marker's contents.
///
/// Mirrors `automerge::hydrate::Value`. Text is carried as its string; marks within nested text are not
/// represented.
pub enum HydratedValue {
    Scalar { value: ScalarValue },
    Map { value: Vec<HydratedField> },
    List { value: Vec<HydratedValue> },
    Text { value: String },
}

/// A key and its value. Maps cross to Swift as lists of these, because two keys that differ here can be equal in a Swift
/// dictionary, which compares strings by canonical equivalence.
pub struct HydratedField {
    pub key: String,
    pub value: HydratedValue,
}

/// A run of text with the marks active over it, or a block marker, from a text object.
///
/// Mirrors `automerge::iter::Span`.
pub enum Span {
    Text {
        text: String,
        marks: HashMap<String, ScalarValue>,
    },
    Block {
        value: Vec<HydratedField>,
    },
}

impl<'a> From<&'a am::hydrate::Value> for HydratedValue {
    fn from(value: &'a am::hydrate::Value) -> Self {
        match value {
            am::hydrate::Value::Scalar(s) => HydratedValue::Scalar { value: s.into() },
            am::hydrate::Value::Map(m) => HydratedValue::Map {
                value: hydrated_map(m),
            },
            am::hydrate::Value::List(l) => HydratedValue::List {
                value: l.iter().map(|item| (&item.value).into()).collect(),
            },
            am::hydrate::Value::Text(t) => HydratedValue::Text { value: t.into() },
        }
    }
}

pub(crate) fn hydrated_map(map: &am::hydrate::Map) -> Vec<HydratedField> {
    map.iter()
        .map(|(key, item)| HydratedField {
            key: key.clone(),
            value: (&item.value).into(),
        })
        .collect()
}

impl From<am::iter::Span> for Span {
    fn from(value: am::iter::Span) -> Self {
        match value {
            am::iter::Span::Text { text, marks } => Span::Text {
                text,
                marks: marks
                    .map(|marks| {
                        marks
                            .iter()
                            .map(|(name, value)| (name.to_string(), value.into()))
                            .collect()
                    })
                    .unwrap_or_default(),
            },
            am::iter::Span::Block(map) => Span::Block {
                value: hydrated_map(&map),
            },
        }
    }
}

impl Span {
    /// Converts to the core's span, creating any text within a block with the document's encoding.
    pub(crate) fn into_core(self, encoding: am::TextEncoding) -> am::iter::Span {
        match self {
            Span::Text { text, marks } => am::iter::Span::Text {
                text,
                marks: if marks.is_empty() {
                    None
                } else {
                    Some(std::sync::Arc::new(
                        marks
                            .into_iter()
                            .map(|(name, value)| (name, am::ScalarValue::from(value)))
                            .collect::<am::marks::MarkSet>(),
                    ))
                },
            },
            Span::Block { value } => am::iter::Span::Block(
                value
                    .into_iter()
                    .map(|field| (field.key, field.value.into_hydrate(encoding)))
                    .collect::<HashMap<_, _>>()
                    .into(),
            ),
        }
    }
}

impl HydratedValue {
    /// Converts to the core's value, creating any text with the document's encoding.
    pub(crate) fn into_hydrate(self, encoding: am::TextEncoding) -> am::hydrate::Value {
        match self {
            HydratedValue::Scalar { value } => am::hydrate::Value::Scalar(value.into()),
            HydratedValue::Map { value } => map_into_hydrate(value, encoding),
            HydratedValue::List { value } => am::hydrate::Value::List(
                value
                    .into_iter()
                    .map(|v| v.into_hydrate(encoding))
                    .collect::<Vec<_>>()
                    .into(),
            ),
            HydratedValue::Text { value } => {
                am::hydrate::Value::Text(am::hydrate::Text::new(encoding, value))
            }
        }
    }
}

pub(crate) fn map_into_hydrate(
    map: Vec<HydratedField>,
    encoding: am::TextEncoding,
) -> am::hydrate::Value {
    am::hydrate::Value::Map(
        map.into_iter()
            .map(|field| (field.key, field.value.into_hydrate(encoding)))
            .collect::<HashMap<_, _>>()
            .into(),
    )
}
