use automerge as am;

use crate::{encoded_changes, ActorId, ChangeHash};

pub struct Change {
    pub actor_id: ActorId,
    pub author: Option<Vec<u8>>,
    pub seq: u64,
    pub start_op: u64,
    pub max_op: u64,
    pub message: Option<String>,
    pub deps: Vec<ChangeHash>,
    pub timestamp: i64,
    pub bytes: Vec<u8>,
    pub hash: ChangeHash,
}

impl From<am::Change> for Change {
    fn from(mut value: am::Change) -> Self {
        Change {
            actor_id: value.actor_id().into(),
            author: value.author().map(|author| author.as_bytes().to_vec()),
            seq: value.seq(),
            start_op: value.start_op().get(),
            max_op: value.max_op(),
            message: value.message().map(String::from),
            deps: value.deps().into_iter().map(ChangeHash::from).collect(),
            timestamp: value.timestamp(),
            bytes: value.bytes().into_owned(),
            hash: value.hash().into(),
        }
    }
}

/// What automerge records about a change, without the change's encoded operations.
pub struct ChangeMetadata {
    pub actor_id: ActorId,
    pub author: Option<Vec<u8>>,
    pub seq: u64,
    pub start_op: u64,
    pub max_op: u64,
    pub message: Option<String>,
    pub deps: Vec<ChangeHash>,
    pub timestamp: i64,
    pub hash: ChangeHash,
}

impl From<am::ChangeMetadata<'_>> for ChangeMetadata {
    fn from(value: am::ChangeMetadata<'_>) -> Self {
        ChangeMetadata {
            actor_id: value.actor.as_ref().into(),
            author: value.author.map(|author| author.as_bytes().to_vec()),
            seq: value.seq,
            start_op: value.start_op,
            max_op: value.max_op,
            message: value.message.map(|message| message.into_owned()),
            deps: value.deps.into_iter().map(ChangeHash::from).collect(),
            timestamp: value.timestamp,
            hash: value.hash.into(),
        }
    }
}

impl From<Change> for am::Change {
    fn from(value: Change) -> Self {
        // Can't fail: a Change's bytes always come from an automerge change this library converted.
        am::Change::try_from(value.bytes.as_slice()).unwrap()
    }
}

#[derive(Debug, thiserror::Error)]
pub enum DecodeChangeError {
    #[error(transparent)]
    Internal(#[from] am::AutomergeError),
    #[error("{0}")]
    InvalidOperation(String),
}

pub fn decode_change(bytes: Vec<u8>) -> Result<Change, DecodeChangeError> {
    let change = am::Change::try_from(bytes.as_slice()).map_err(am::AutomergeError::from)?;
    // That doesn't check the checksum (automerge/automerge#1849), but reading the same bytes as a group does.
    am::LoadedGroup::try_from(bytes.as_slice())?;
    Ok(change.into())
}

/// Decodes the changes that `Doc::apply_encoded_changes` would apply, or fails where it would.
pub fn decode_changes(data: Vec<u8>) -> Result<Vec<Change>, DecodeChangeError> {
    // The encoding only affects how a saved document counts positions in text, which its changes don't do.
    match encoded_changes::decode(&data, am::TextEncoding::UnicodeCodePoint) {
        (_, Some(damage)) => Err(damage.into()),
        (changes, None) => Ok(changes.into_iter().map(Change::from).collect()),
    }
}
