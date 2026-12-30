use std::cmp::Ordering;
use std::collections::{HashMap, HashSet};
use std::ops::Bound;
use std::sync::{Arc, RwLock, RwLockWriteGuard};

use automerge::{self as am, sync::SyncDoc, CursorPosition};
use automerge::{transaction::Transactable, ReadDoc};

use crate::actor_id::ActorId;
use crate::candidate::Candidate;
use crate::cursor::MoveCursor;
use crate::element_id::ElementId;
use crate::encoded_changes;
use crate::lock::{restore_on_failure, restore_on_panic};
use crate::mark::{ExpandMark, KeyValue, Mark};
use crate::patches::Patch;
use crate::span::{hydrated_map, map_into_hydrate, HydratedField, HydratedValue, Span};
use crate::text_encoding::TextEncoding;

use crate::{
    Change, ChangeHash, ChangeMetadata, Cursor, ObjId, ObjType, PathElement, ScalarValue,
    SyncState, Value,
};

#[derive(Debug, thiserror::Error)]
pub enum DocError {
    #[error("WrongObjectType")]
    WrongObjectType,
    #[error("The object isn't in this document")]
    UnknownObject,
    #[error("Index {0} is out of bounds")]
    InvalidIndex(u64),
    #[error("Index {0} is inside a character")]
    InsideCharacter(u64),
    #[error("The cursor doesn't belong to this object")]
    InvalidCursor,
    #[error("The value isn't a counter")]
    NotACounter,
    #[error("The document doesn't have that version")]
    UnknownHeads,
    #[error("The actor already has different changes")]
    ActorInUse,
    #[error("Internal error: {0}")]
    Internal(automerge::AutomergeError),
}

impl From<am::AutomergeError> for DocError {
    fn from(error: am::AutomergeError) -> Self {
        use am::AutomergeError as E;
        match error {
            E::InvalidOp(_) => Self::WrongObjectType,
            E::InvalidObjId(_) | E::InvalidObjIdFormat(_) | E::NotAnObject => Self::UnknownObject,
            E::InvalidIndex(index) => Self::InvalidIndex(index as u64),
            E::InvalidCursor(_) | E::InvalidCursorOp | E::InvalidCursorFormat => {
                Self::InvalidCursor
            }
            E::MissingCounter => Self::NotACounter,
            E::MissingHash(_) | E::InvalidHash(_) => Self::UnknownHeads,
            E::ActorAuthorMismatch { .. } | E::DuplicateSeqNumber(..) | E::DuplicateActorId(_) => {
                Self::ActorInUse
            }
            other => Self::Internal(other),
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum LoadError {
    #[error(transparent)]
    Internal(#[from] automerge::AutomergeError),
}

#[derive(Debug, thiserror::Error)]
pub enum ReceiveSyncError {
    #[error(transparent)]
    Internal(#[from] am::AutomergeError),
    #[error("Invalid message")]
    InvalidMessage,
}

fn key_value(item: am::iter::MapRangeItem<'_>) -> KeyValue {
    let id = item.id();
    KeyValue {
        key: item.key.into(),
        value: (item.value.into_value(), id).into(),
    }
}

type DocGuard<'a> = RwLockWriteGuard<'a, am::AutoCommit>;

pub struct Stats {
    pub changes: u64,
    pub operations: u64,
    pub actors: u64,
}

fn commit_options(message: Option<String>, time: i64) -> am::transaction::CommitOptions {
    let mut options = am::transaction::CommitOptions::default();
    options.set_time(time);
    if let Some(message) = message {
        options.set_message(message);
    }
    options
}

/// Keep impossible indices past the end without overflowing when Hexane adds
/// one to seek a prefix. Rust allocations cannot exceed isize::MAX bytes.
pub(crate) fn to_index(value: u64) -> usize {
    value.min(isize::MAX as u64) as usize
}

/// Converts a splice's delete count from Swift to the `isize` automerge uses, saturating on 32-bit
/// targets rather than wrapping. Deletes past either end of an object are already clamped or
/// rejected, so a saturated count behaves like the original one.
pub(crate) fn to_delete_count(value: i64) -> isize {
    isize::try_from(value).unwrap_or(if value < 0 { isize::MIN } else { isize::MAX })
}

/// A document, behind locks because Swift can hold it from any thread.
///
/// Swift edits it only inside a transaction, and opens one at a time. Snapshots share it and can read it from any
/// thread, including while a transaction is open, so nothing here may commit the transaction except `commit_with`.
/// Whatever the core can only do between transactions goes through `committed`.
pub struct Doc(RwLock<automerge::AutoCommit>);

/// Only an attested document can refuse to sync or to change its author, and this wrapper never makes or loads one.
const NEVER_ATTESTED: &str = "the document isn't attested";

impl From<am::AutoCommit> for Doc {
    fn from(doc: am::AutoCommit) -> Self {
        Self(RwLock::new(doc))
    }
}

impl Doc {
    pub(crate) fn new() -> Self {
        Self::from(automerge::AutoCommit::default())
    }

    pub(crate) fn new_with_actor(actor: ActorId) -> Self {
        let doc = Self::new();
        doc.set_actor(actor)
            .expect("a new document has no changes that could bind the actor to an author");
        doc
    }

    pub fn new_with_text_encoding(text_encoding: TextEncoding, author: Option<Vec<u8>>) -> Self {
        let config = am::Config::default()
            .text_encoding(text_encoding.into())
            .author(author.map(am::Author::from));
        Self::from(am::AutoCommit::from_config(config))
    }

    pub fn text_encoding(&self) -> TextEncoding {
        crate::lock::read(&self.0).text_encoding().into()
    }

    pub fn actor_id(&self) -> ActorId {
        crate::lock::read(&self.0).get_actor().into()
    }

    /// Fails if the actor already has changes under a different author, or under none.
    // automerge prefers to choose actors itself, but tests and tools need to fix them.
    #[allow(deprecated)]
    pub fn set_actor(&self, actor: ActorId) -> Result<(), DocError> {
        crate::lock::write(&self.0).set_actor(actor.into())?;
        Ok(())
    }

    pub fn author(&self) -> Option<Vec<u8>> {
        let doc = crate::lock::read(&self.0);
        doc.get_author().map(|author| author.as_bytes().to_vec())
    }

    /// automerge fixes a document's author when it's created, so this replaces the document with a
    /// fork that has the new author and a new actor.
    pub fn set_author(&self, author: Option<Vec<u8>>) {
        let mut doc = crate::lock::write(&self.0);
        let author = author.map(am::Author::from);
        if author.as_ref() != doc.get_author() {
            let fork = doc.fork_with_author(author).expect(NEVER_ATTESTED);
            *doc = fork;
        }
    }

    pub fn authors(&self) -> Vec<Vec<u8>> {
        let doc = crate::lock::read(&self.0);
        doc.get_authors()
            .iter()
            .map(|author| author.as_bytes().to_vec())
            .collect()
    }

    pub fn author_for_actor(&self, actor: ActorId) -> Option<Vec<u8>> {
        let doc = crate::lock::read(&self.0);
        doc.get_author_for_actor(&actor.into())
            .map(|author| author.as_bytes().to_vec())
    }

    pub fn actors_for_author(&self, author: Vec<u8>) -> Vec<ActorId> {
        let doc = crate::lock::read(&self.0);
        doc.get_actors_for_author(&am::Author::from(author))
            .iter()
            .map(ActorId::from)
            .collect()
    }

    pub fn delete_in_map(&self, obj: ObjId, key: String) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_map(&*doc, &obj)?;
        Ok(doc.delete(&obj, key)?)
    }

    pub fn delete_in_list(&self, obj: ObjId, index: u64) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_list(&*doc, &obj)?;
        Ok(doc.delete(&obj, to_index(index))?)
    }

    pub fn increment_in_map(&self, obj: ObjId, key: String, by: i64) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_map(&*doc, &obj)?;
        Ok(doc.increment(&obj, key, by)?)
    }

    pub fn increment_in_list(&self, obj: ObjId, index: u64, by: i64) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_list(&*doc, &obj)?;
        Ok(doc.increment(&obj, to_index(index), by)?)
    }

    pub fn get_in_map(&self, obj: ObjId, key: String) -> Result<Option<Value>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_map(&*doc, &obj)?;
        Ok(doc.get(obj, key)?.map(|v| v.into()))
    }

    pub fn get_in_list(&self, obj: ObjId, idx: u64) -> Result<Option<Value>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_sequence(&*doc, &obj)?;
        Ok(doc.get(obj, to_index(idx))?.map(|v| v.into()))
    }

    pub fn get_at_in_map(
        &self,
        obj: ObjId,
        key: String,
        heads: Vec<ChangeHash>,
    ) -> Result<Option<Value>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads.into_iter().map(|h| h.into()).collect::<Vec<_>>();
        assert_map(&*doc, &obj)?;
        Ok(doc.get_at(obj, key, &heads)?.map(|v| v.into()))
    }

    pub fn get_at_in_list(
        &self,
        obj: ObjId,
        idx: u64,
        heads: Vec<ChangeHash>,
    ) -> Result<Option<Value>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads.into_iter().map(|h| h.into()).collect::<Vec<_>>();
        assert_sequence(&*doc, &obj)?;
        Ok(doc.get_at(obj, to_index(idx), &heads)?.map(|v| v.into()))
    }

    pub fn candidates_in_map(
        &self,
        obj: ObjId,
        key: String,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<Candidate>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_map(&*doc, &obj)?;
        candidates(&doc, &obj, key.into(), heads)
    }

    pub fn candidates_in_list(
        &self,
        obj: ObjId,
        index: u64,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<Candidate>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_sequence(&*doc, &obj)?;
        candidates(&doc, &obj, to_index(index).into(), heads)
    }

    pub fn map_entries(&self, obj: ObjId) -> Result<Vec<KeyValue>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_map(&*doc, &obj)?;
        Ok(doc.map_range(&obj, ..).map(key_value).collect::<Vec<_>>())
    }

    pub fn map_entries_at(
        &self,
        obj: ObjId,
        heads: Vec<ChangeHash>,
    ) -> Result<Vec<KeyValue>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        let heads = heads.into_iter().map(|h| h.into()).collect::<Vec<_>>();
        assert_map(&*doc, &obj)?;
        Ok(doc
            .map_range_at(&obj, .., &heads)
            .map(key_value)
            .collect::<Vec<_>>())
    }

    /// The entries whose keys are from `start` up to, but not including, `end`, comparing them byte by byte.
    pub fn map_entries_in_range(
        &self,
        obj: ObjId,
        start: String,
        end: Option<String>,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<KeyValue>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_map(&*doc, &obj)?;
        // Swift orders some strings differently, so its ranges can be backwards here.
        if end.as_ref().is_some_and(|end| *end <= start) {
            return Ok(Vec::new());
        }
        let range = (
            Bound::Included(start),
            end.map_or(Bound::Unbounded, Bound::Excluded),
        );
        Ok(match heads {
            Some(heads) => {
                let heads: Vec<am::ChangeHash> = heads.into_iter().map(Into::into).collect();
                doc.map_range_at(&obj, range, &heads)
                    .map(key_value)
                    .collect()
            }
            None => doc.map_range(&obj, range).map(key_value).collect(),
        })
    }

    pub fn values(&self, obj: ObjId) -> Result<Vec<Value>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_list(&*doc, &obj)?;
        Ok(doc.values(&obj).map(Value::from).collect::<Vec<_>>())
    }

    pub fn values_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> Result<Vec<Value>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        assert_list(&*doc, &obj)?;
        Ok(doc
            .values_at(&obj, &heads)
            .map(Value::from)
            .collect::<Vec<_>>())
    }

    /// The values from `start` up to, but not including, `end`, which can be past the list's end.
    pub fn values_in_range(
        &self,
        obj: ObjId,
        start: u64,
        end: u64,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<Value>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_list(&*doc, &obj)?;
        let range = to_index(start)..to_index(end);
        let value = |item: am::iter::ListRangeItem<'_>| {
            let id = item.id();
            Value::from((item.value.into_value(), id))
        };
        Ok(match heads {
            Some(heads) => {
                let heads: Vec<am::ChangeHash> = heads.into_iter().map(Into::into).collect();
                doc.list_range_at(&obj, range, &heads).map(value).collect()
            }
            None => doc.list_range(&obj, range).map(value).collect(),
        })
    }

    pub fn length(&self, obj: ObjId) -> u64 {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        doc.length(obj) as u64
    }

    pub fn length_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> u64 {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        doc.length_at(obj, &heads) as u64
    }

    pub fn object_type(&self, obj: ObjId) -> Result<ObjType, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        Ok(doc.object_type(obj)?.into())
    }

    /// An object's type, if the version at `heads` has the operation that made it.
    ///
    /// The core looks objects up in every operation it has, including those of an open transaction and of later
    /// changes.
    pub fn object_type_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> Result<ObjType, DocError> {
        let id = am::ObjId::from(obj.clone());
        if id == am::ROOT {
            return Ok(ObjType::Map);
        }
        // An operation in an open transaction has no change yet.
        let change = crate::lock::read(&self.0).hash_for_opid(&id);
        match change {
            Some(change) if self.covers(heads, vec![change.into()]) => self.object_type(obj),
            _ => Err(DocError::UnknownObject),
        }
    }

    pub fn cursor(
        &self,
        obj: ObjId,
        position: u64,
        move_cursor: MoveCursor,
    ) -> Result<Cursor, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let index = to_index(position);
        let position = if index >= doc.length(&obj) {
            CursorPosition::End
        } else {
            CursorPosition::Index(index)
        };
        doc.get_cursor_moving(&obj, position, None, move_cursor.into())
            .map(|c| c.into())
            .map_err(DocError::from)
    }

    pub fn cursor_at(
        &self,
        obj: ObjId,
        position: u64,
        heads: Vec<ChangeHash>,
        move_cursor: MoveCursor,
    ) -> Result<Cursor, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        let index = to_index(position);
        // Compare against the length at `heads`, not the current length: the text may have grown or
        // shrunk since.
        let cursor_position = if index >= doc.length_at(&obj, &heads) {
            CursorPosition::End
        } else {
            CursorPosition::Index(index)
        };
        doc.get_cursor_moving(
            &obj,
            cursor_position,
            Some((&heads).into()),
            move_cursor.into(),
        )
        .map(|c| c.into())
        .map_err(DocError::from)
    }

    pub fn cursor_position(&self, obj: ObjId, cursor: Cursor) -> Result<u64, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        doc.get_cursor_position(obj, &cursor.into(), None)
            .map(|cursor| cursor as u64)
            .map_err(DocError::from)
    }

    pub fn cursor_position_at(
        &self,
        obj: ObjId,
        cursor: Cursor,
        heads: Vec<ChangeHash>,
    ) -> Result<u64, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        doc.get_cursor_position(obj, &cursor.into(), Some((&heads).into()))
            .map(|cursor| cursor as u64)
            .map_err(DocError::from)
    }

    pub fn element_ids(
        &self,
        obj: ObjId,
        start: u64,
        end: u64,
    ) -> Result<Vec<ElementId>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        element_ids(&doc, &obj, start, end, None)
    }

    pub fn element_ids_at(
        &self,
        obj: ObjId,
        start: u64,
        end: u64,
        heads: Vec<ChangeHash>,
    ) -> Result<Vec<ElementId>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        element_ids(&doc, &obj, start, end, Some(&heads))
    }

    pub fn element_position(&self, obj: ObjId, id: ElementId) -> Result<Option<u64>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        element_position(&doc, &obj, id, None)
    }

    pub fn element_position_at(
        &self,
        obj: ObjId,
        id: ElementId,
        heads: Vec<ChangeHash>,
    ) -> Result<Option<u64>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        element_position(&doc, &obj, id, Some(&heads))
    }

    pub fn text(&self, obj: ObjId) -> Result<String, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_text(&*doc, &obj)?;
        Ok(doc.text(obj)?)
    }

    pub fn text_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> Result<String, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_text(&*doc, &obj)?;
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        Ok(doc.text_at(obj, &heads)?)
    }

    pub fn splice_text(
        &self,
        obj: ObjId,
        start: u64,
        delete: i64,
        value: String,
    ) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_text(&*doc, &obj)?;
        assert_boundary(&doc, &obj, start)?;
        if delete > 0 {
            assert_boundary(&doc, &obj, start.saturating_add(delete.unsigned_abs()))?;
        }
        doc.splice_text(
            &obj,
            to_index(start),
            to_delete_count(delete),
            value.as_str(),
        )?;
        Ok(())
    }

    pub fn update_text(&self, obj: ObjId, value: String) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_text(&*doc, &obj)?;
        doc.update_text(&obj, value)?;
        Ok(())
    }

    /// Replaces a range of a list with values, which can be nested.
    pub fn splice(
        &self,
        obj: ObjId,
        start: u64,
        delete: i64,
        values: Vec<HydratedValue>,
    ) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_list(&*doc, &obj)?;
        let encoding = doc.text_encoding();
        doc.splice(
            &obj,
            to_index(start),
            to_delete_count(delete),
            values.into_iter().map(|value| value.into_hydrate(encoding)),
        )?;
        Ok(())
    }

    pub fn mark(
        &self,
        obj: ObjId,
        start: u64,
        end: u64,
        expand: ExpandMark,
        name: String,
        value: ScalarValue,
    ) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_text(&*doc, &obj)?;
        // Check the range before calling automerge: its mark applies the start of a mark whose end
        // is out of bounds before returning the error, and very large indices overflow inside it.
        let length = doc.length(&obj) as u64;
        if let Some(out_of_bounds) = [start, end].into_iter().find(|&index| index > length) {
            return Err(am::AutomergeError::InvalidIndex(to_index(out_of_bounds)).into());
        }
        assert_boundary(&doc, &obj, start)?;
        assert_boundary(&doc, &obj, end)?;
        let mark = am::marks::Mark::new(name, value, to_index(start), to_index(end));
        doc.mark(obj, mark, expand.into())?;
        Ok(())
    }

    pub fn unmark(
        &self,
        obj: ObjId,
        start: u64,
        end: u64,
        expand: ExpandMark,
        name: String,
    ) -> Result<(), DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_text(&*doc, &obj)?;
        // Check the range first, for the same reasons as in `mark`.
        let length = doc.length(&obj) as u64;
        if let Some(out_of_bounds) = [start, end].into_iter().find(|&index| index > length) {
            return Err(am::AutomergeError::InvalidIndex(to_index(out_of_bounds)).into());
        }
        assert_boundary(&doc, &obj, start)?;
        assert_boundary(&doc, &obj, end)?;
        doc.unmark(obj, &name, to_index(start), to_index(end), expand.into())?;
        Ok(())
    }

    pub fn marks(&self, obj: ObjId) -> Result<Vec<Mark>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_text(&*doc, &obj)?;
        Ok(doc
            .marks(obj)?
            .into_iter()
            .map(|m| Mark::from(&m))
            .collect())
    }

    pub fn marks_at_index(
        &self,
        obj: ObjId,
        index: u64,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<Mark>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_text(&*doc, &obj)?;
        let heads = heads.map(|heads| {
            heads
                .into_iter()
                .map(am::ChangeHash::from)
                .collect::<Vec<_>>()
        });
        let marks = doc.get_marks(
            obj,
            to_index(index),
            heads.as_ref().map(|heads| heads.into()),
        )?;
        Ok(Mark::from_markset(marks, index))
    }

    pub fn marks_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> Result<Vec<Mark>, DocError> {
        let obj = am::ObjId::from(obj);
        let doc = crate::lock::read(&self.0);
        assert_text(&*doc, &obj)?;
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        Ok(doc
            .marks_at(obj, &heads)?
            .into_iter()
            .map(|m| Mark::from(&m))
            .collect())
    }

    pub fn split_block_with_value(
        &self,
        obj: ObjId,
        index: u64,
        block: Vec<HydratedField>,
    ) -> Result<ObjId, DocError> {
        let mut doc = crate::lock::write(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        let block = map_into_hydrate(block, doc.text_encoding());
        assert_boundary(&doc, &obj, index)?;
        let id = doc.split_block(obj, to_index(index))?;
        doc.update_object(&id, &block).map_err(DocError::from)?;
        Ok(id.into())
    }

    pub fn join_block(&self, obj: ObjId, index: u64) -> Result<(), DocError> {
        let mut doc = crate::lock::write(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        assert_block(&doc, &obj, index)?;
        doc.join_block(obj, to_index(index))?;
        Ok(())
    }

    pub fn update_block(
        &self,
        obj: ObjId,
        index: u64,
        block: Vec<HydratedField>,
    ) -> Result<ObjId, DocError> {
        let mut doc = crate::lock::write(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        assert_block(&doc, &obj, index)?;
        let block = map_into_hydrate(block, doc.text_encoding());
        let id = doc.replace_block(obj, to_index(index))?;
        doc.update_object(&id, &block).map_err(DocError::from)?;
        Ok(id.into())
    }

    pub fn update_spans(
        &self,
        obj: ObjId,
        spans: Vec<Span>,
        default_expand: ExpandMark,
        per_mark_expands: HashMap<String, ExpandMark>,
    ) -> Result<(), DocError> {
        let mut doc = crate::lock::write(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        let encoding = doc.text_encoding();
        let config = per_mark_expands.into_iter().fold(
            am::marks::UpdateSpansConfig::default().with_default_expand(default_expand.into()),
            |config, (name, expand)| config.with_mark_expand(name, expand.into()),
        );
        let spans = spans
            .into_iter()
            .map(|span| span.into_core(encoding))
            .collect::<Vec<_>>();
        crate::update_spans::update_spans(&mut doc, &obj, config, spans)?;
        Ok(())
    }

    pub fn get_block(
        &self,
        obj: ObjId,
        index: u64,
    ) -> Result<Option<Vec<HydratedField>>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        block_value(&*doc, &obj, index, None)
    }

    pub fn get_block_at(
        &self,
        obj: ObjId,
        index: u64,
        heads: Vec<ChangeHash>,
    ) -> Result<Option<Vec<HydratedField>>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        block_value(&*doc, &obj, index, Some(&heads))
    }

    pub fn spans(&self, obj: ObjId) -> Result<Vec<Span>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        Ok(doc.spans(obj)?.map(Span::from).collect())
    }

    pub fn spans_at(&self, obj: ObjId, heads: Vec<ChangeHash>) -> Result<Vec<Span>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        assert_text(&*doc, &obj)?;
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        Ok(doc.spans_at(obj, &heads)?.map(Span::from).collect())
    }

    /// Merges the changes that `heads` covers from the other document, ignoring its open transaction.
    pub fn merge(&self, other: Arc<Self>, heads: Vec<ChangeHash>) -> Result<(), DocError> {
        let mut wanted: Vec<am::ChangeHash> = heads.iter().cloned().map(Into::into).collect();
        wanted.sort_unstable();
        {
            let Some((mut doc, mut other)) = self.lock_to_merge(&other) else {
                return Ok(());
            };
            if other.pending_ops() == 0 {
                let mut current = other.get_heads();
                current.sort_unstable();
                if current == wanted {
                    restore_on_panic(&mut *doc, |doc| doc.merge(&mut other))?;
                    return Ok(());
                }
            }
        }
        let mut version = other.at(heads, |other| Ok(other.clone()))?;
        let mut doc = crate::lock::write(&self.0);
        restore_on_panic(&mut *doc, |doc| doc.merge(&mut version))?;
        Ok(())
    }

    /// Locks this document and the one to merge into it, this one first in the result.
    ///
    /// Always takes the two locks in the order of the documents' addresses. If two threads merged a pair of
    /// documents in opposite directions and each locked its own document first, both would wait forever.
    ///
    /// Returns `None` if they're the same document, which can't be locked twice and has nothing to merge.
    fn lock_to_merge<'a>(&'a self, other: &'a Self) -> Option<(DocGuard<'a>, DocGuard<'a>)> {
        match std::ptr::from_ref(self).cmp(&std::ptr::from_ref(other)) {
            Ordering::Equal => None,
            Ordering::Less => {
                let doc = crate::lock::write(&self.0);
                Some((doc, crate::lock::write(&other.0)))
            }
            Ordering::Greater => {
                let other = crate::lock::write(&other.0);
                Some((crate::lock::write(&self.0), other))
            }
        }
    }

    pub fn commit_with(&self, message: Option<String>, time: i64) {
        let mut doc = crate::lock::write(&self.0);
        doc.commit_with(commit_options(message, time));
    }

    pub fn empty_change(&self, message: Option<String>, time: i64) -> ChangeHash {
        crate::lock::write(&self.0)
            .empty_change(commit_options(message, time))
            .into()
    }

    pub fn rollback(&self) -> u64 {
        crate::lock::write(&self.0).rollback() as u64
    }

    /// Saves the version at `heads`.
    pub fn save(&self, heads: Vec<ChangeHash>) -> Result<Vec<u8>, DocError> {
        self.at(heads, |doc| Ok(doc.save()))
    }

    /// Saves the latest version, and the changes that wait for others to arrive.
    pub fn save_all(&self) -> Vec<u8> {
        self.committed(|doc| doc.save())
    }

    pub fn load_with_text_encoding(
        bytes: Vec<u8>,
        text_encoding: TextEncoding,
        author: Option<Vec<u8>>,
        allow_missing_changes: bool,
    ) -> Result<Self, LoadError> {
        let mut options = am::LoadOptions::new().text_encoding(text_encoding.into());
        if allow_missing_changes {
            options = options.on_partial_load(am::OnPartialLoad::Ignore);
        }
        if let Some(author) = author {
            options = options.author(am::Author::from(author));
        }
        let ac = automerge::AutoCommit::load_with_options(bytes.as_slice(), options)?;
        Ok(Self::from(ac))
    }

    /// Recovers the current contents of a document that fails to load, as a new document whose
    /// contents are pending in its first transaction. The original history, marks and conflicting
    /// values are lost.
    pub fn rescue(
        bytes: Vec<u8>,
        text_encoding: TextEncoding,
        author: Option<Vec<u8>>,
    ) -> Result<Self, LoadError> {
        let value = am::Automerge::rescue(bytes.as_slice())?;
        let mut ac = am::AutoCommit::new_with_encoding(text_encoding.into())
            .fork_with_author(author.map(am::Author::from))
            .expect(NEVER_ATTESTED);
        // The root of a document is always a map.
        if let am::hydrate::Value::Map(root) = value {
            ac.init_root_from_hydrate(&root)?;
        }
        Ok(Self::from(ac))
    }

    pub fn generate_sync_message(&self, sync_state: Arc<SyncState>) -> Option<Vec<u8>> {
        let mut state = crate::lock::write(&sync_state.0);
        self.committed(|doc| {
            let sync = doc.sync().expect(NEVER_ATTESTED);
            sync.generate_sync_message(&mut state)
                .map(|msg| msg.encode())
        })
    }

    pub fn has_our_changes(&self, sync_state: Arc<SyncState>) -> bool {
        let state = crate::lock::read(&sync_state.0);
        self.committed(|doc| doc.has_our_changes(&state))
    }

    pub fn receive_sync_message(
        &self,
        sync_state: Arc<SyncState>,
        message: Vec<u8>,
    ) -> Result<(), ReceiveSyncError> {
        let message =
            am::sync::Message::decode(&message).map_err(|_| ReceiveSyncError::InvalidMessage)?;
        let mut state = crate::lock::write(&sync_state.0);
        let mut doc = crate::lock::write(&self.0);
        restore_on_panic(&mut *state, |state| {
            restore_on_panic(&mut *doc, |doc| {
                doc.sync()?.receive_sync_message(state, message)
            })
        })?;
        Ok(())
    }

    pub fn fork(
        &self,
        heads: Vec<ChangeHash>,
        author: Option<Vec<u8>>,
    ) -> Result<Arc<Self>, DocError> {
        let copy = self.at(heads, |doc| Ok(Self::from(doc.fork())))?;
        copy.set_author(author);
        Ok(Arc::new(copy))
    }

    /// Copies the version at `heads` and its history, with the content replaced by random values. The copy has no author.
    pub fn anonymized(&self, heads: Vec<ChangeHash>) -> Result<Arc<Self>, DocError> {
        // Rewriting the history is slow, so do it after `at` has let go of the document.
        let mut original = self.at(heads, |doc| Ok(doc.fork()))?;
        let anonymized = am::anonymize::anonymize(original.document()).map_err(|error| {
            DocError::Internal(match error {
                am::AnonymizeError::Apply(error) => error,
                am::AnonymizeError::MissingDependency { dependency, .. } => {
                    am::AutomergeError::MissingHash(dependency)
                }
            })
        })?;
        let options = am::LoadOptions::new().text_encoding(anonymized.text_encoding());
        let copy = am::AutoCommit::load_with_options(&anonymized.save(), options)?;
        Ok(Arc::new(Self::from(copy)))
    }

    pub fn heads(&self) -> Vec<ChangeHash> {
        self.committed(|doc| doc.get_heads().into_iter().map(ChangeHash::from).collect())
    }

    /// Runs `f` on the last committed version.
    ///
    /// The core commits an open transaction before it forks, saves, compares or lists changes. If one has edits, this
    /// uses a copy without them.
    fn committed<T>(&self, f: impl FnOnce(&mut am::AutoCommit) -> T) -> T {
        let mut doc = crate::lock::write(&self.0);
        if doc.pending_ops() == 0 {
            return f(&mut doc);
        }
        let mut copy = doc.clone();
        drop(doc);
        copy.rollback();
        f(&mut copy)
    }

    /// Runs `f` on a document that has only the changes that `heads` covers.
    fn at<T>(
        &self,
        heads: Vec<ChangeHash>,
        f: impl FnOnce(&mut am::AutoCommit) -> Result<T, DocError>,
    ) -> Result<T, DocError> {
        let mut heads: Vec<am::ChangeHash> = heads.into_iter().map(Into::into).collect();
        heads.sort_unstable();
        let copy = self.committed(|doc| {
            let mut current = doc.get_heads();
            current.sort_unstable();
            // The core saves and forks changes that wait for others too, but they aren't in this version.
            if current == heads && doc.get_missing_deps(&[]).is_empty() {
                Ok(f(doc))
            } else {
                Err((doc.clone(), f))
            }
        });
        match copy {
            Ok(result) => result,
            // Building an earlier version is slow, so do it after `committed` has let go of the document.
            Err((mut doc, f)) => f(&mut doc.fork_at(&heads)?),
        }
    }

    /// Whether the document has every one of these changes.
    pub fn has_changes(&self, hashes: Vec<ChangeHash>) -> bool {
        self.committed(|doc| {
            hashes
                .into_iter()
                .all(|hash| doc.get_change_meta_by_hash(&hash.into()).is_some())
        })
    }

    /// Leaves out changes that others in the list already include. `None` if the document doesn't have them all.
    pub fn latest(&self, hashes: Vec<ChangeHash>) -> Option<Vec<ChangeHash>> {
        let hashes: Vec<am::ChangeHash> = hashes.into_iter().map(Into::into).collect();
        self.committed(|doc| {
            if !hashes
                .iter()
                .all(|hash| doc.get_change_meta_by_hash(hash).is_some())
            {
                return None;
            }
            if hashes.len() < 2 {
                return Some(hashes.into_iter().map(ChangeHash::from).collect());
            }
            let latest = hashes.iter().filter(|hash| {
                let others: Vec<_> = hashes.iter().filter(|h| h != hash).copied().collect();
                doc.get_changes_meta(&others)
                    .iter()
                    .any(|change| change.hash == **hash)
            });
            Some(latest.map(|hash| ChangeHash::from(*hash)).collect())
        })
    }

    /// Whether the version at `heads` includes every one of these changes.
    pub fn covers(&self, heads: Vec<ChangeHash>, hashes: Vec<ChangeHash>) -> bool {
        let mut heads: Vec<am::ChangeHash> = heads.into_iter().map(Into::into).collect();
        heads.sort_unstable();
        let hashes: Vec<am::ChangeHash> = hashes.into_iter().map(Into::into).collect();
        self.committed(|doc| {
            if !hashes
                .iter()
                .all(|hash| doc.get_change_meta_by_hash(hash).is_some())
            {
                return false;
            }
            let mut current = doc.get_heads();
            current.sort_unstable();
            current == heads
                || hashes == heads
                || doc
                    .get_changes_meta(&heads)
                    .iter()
                    .all(|later| !hashes.contains(&later.hash))
        })
    }

    /// Reads an object and everything in it.
    pub fn hydrate(
        &self,
        obj: ObjId,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<HydratedValue, DocError> {
        let obj = am::ObjId::from(obj);
        let heads = heads.map(|heads| {
            heads
                .into_iter()
                .map(am::ChangeHash::from)
                .collect::<Vec<_>>()
        });
        let doc = crate::lock::read(&self.0);
        let value = doc.hydrate(&obj, heads.as_deref().map(Into::into))?;
        Ok((&value).into())
    }

    /// Sets a key to a nested value, and returns the new object if it isn't a scalar.
    pub fn put_value_in_map(
        &self,
        obj: ObjId,
        key: String,
        value: HydratedValue,
    ) -> Result<Option<ObjId>, DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_map(&*doc, &obj)?;
        put_value(&mut doc, &obj, key.into(), value, false)
    }

    /// Sets or inserts a nested value in a list, and returns the new object if it isn't a scalar.
    pub fn put_value_in_list(
        &self,
        obj: ObjId,
        index: u64,
        value: HydratedValue,
        insert: bool,
    ) -> Result<Option<ObjId>, DocError> {
        let obj = am::ObjId::from(obj);
        let mut doc = crate::lock::write(&self.0);
        assert_list(&*doc, &obj)?;
        put_value(&mut doc, &obj, to_index(index).into(), value, insert)
    }

    /// Can't fail except by panicking, which UniFFI turns into an error only for a function that returns a `Result`.
    pub fn difference(
        &self,
        before: Vec<ChangeHash>,
        after: Vec<ChangeHash>,
    ) -> Result<Vec<Patch>, DocError> {
        let lhs = before
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        let rhs = after
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        self.committed(|doc| {
            let patches = doc.diff(&lhs, &rhs);
            Ok(crate::list_winners::correct(patches, doc, &rhs, true)
                .into_iter()
                .flat_map(|patch| Patch::from_core(patch, doc, &rhs))
                .collect())
        })
    }

    pub fn object_difference(
        &self,
        obj: ObjId,
        before: Vec<ChangeHash>,
        after: Vec<ChangeHash>,
        recursive: bool,
    ) -> Result<Vec<Patch>, DocError> {
        let obj = am::ObjId::from(obj);
        let before: Vec<_> = before.into_iter().map(am::ChangeHash::from).collect();
        let after: Vec<_> = after.into_iter().map(am::ChangeHash::from).collect();
        self.committed(|doc| {
            let patches = doc.diff_obj(&obj, &before, &after, recursive)?;
            Ok(
                crate::list_winners::correct(patches, doc, &after, recursive)
                    .into_iter()
                    .flat_map(|patch| Patch::from_core(patch, doc, &after))
                    .collect(),
            )
        })
    }

    pub fn stats(&self) -> Stats {
        let stats = crate::lock::read(&self.0).stats();
        Stats {
            changes: stats.num_changes,
            operations: stats.num_ops,
            actors: stats.num_actors,
        }
    }

    pub fn change_by_hash(&self, hash: ChangeHash) -> Option<Change> {
        let doc = crate::lock::read(&self.0);
        doc.get_change_by_hash(&am::ChangeHash::from(hash))
            .map(|m| Change::from(m.clone()))
    }

    /// The change that made an operation, if the version at `heads` has it.
    pub fn change_of_operation(
        &self,
        actor: ActorId,
        counter: u64,
        heads: Vec<ChangeHash>,
    ) -> Option<ChangeMetadata> {
        let id = am::ObjId::Id(counter, actor.into(), 0);
        // An operation in an open transaction has no change yet.
        let hash = crate::lock::read(&self.0).hash_for_opid(&id)?;
        if !self.covers(heads, vec![hash.into()]) {
            return None;
        }
        self.committed(|doc| doc.get_change_meta_by_hash(&hash).map(ChangeMetadata::from))
    }

    /// The changes that `heads` covers and `since` doesn't, oldest first.
    pub fn changes_metadata(
        &self,
        since: Vec<ChangeHash>,
        heads: Vec<ChangeHash>,
    ) -> Vec<ChangeMetadata> {
        let since: Vec<_> = since.into_iter().map(am::ChangeHash::from).collect();
        let heads: Vec<_> = heads.into_iter().map(am::ChangeHash::from).collect();
        self.committed(|doc| {
            let later = changes_after(doc, &heads);
            doc.get_changes_meta(&since)
                .into_iter()
                .filter(|change| !later.contains(&change.hash))
                .map(ChangeMetadata::from)
                .collect()
        })
    }

    pub fn missing_deps(&self, heads: Vec<ChangeHash>) -> Vec<ChangeHash> {
        let heads = heads
            .into_iter()
            .map(am::ChangeHash::from)
            .collect::<Vec<_>>();
        let doc = crate::lock::read(&self.0);
        doc.get_missing_deps(&heads)
            .into_iter()
            .map(ChangeHash::from)
            .collect()
    }

    pub fn path(
        &self,
        obj: ObjId,
        heads: Option<Vec<ChangeHash>>,
    ) -> Result<Vec<PathElement>, DocError> {
        let doc = crate::lock::read(&self.0);
        let obj = am::ObjId::from(obj);
        let path = match heads {
            Some(heads) => {
                let heads: Vec<_> = heads.into_iter().map(am::ChangeHash::from).collect();
                doc.parents_at(obj, &heads)?.path()
            }
            None => doc.parents(obj)?.path(),
        };
        Ok(path
            .into_iter()
            .map(|(id, prop)| PathElement::new(prop, id))
            .collect::<Vec<_>>())
    }

    /// Encodes the changes that `heads` covers and `since` doesn't.
    pub fn encode_changes(&self, since: Vec<ChangeHash>, heads: Vec<ChangeHash>) -> Vec<u8> {
        let since: Vec<_> = since.into_iter().map(am::ChangeHash::from).collect();
        let heads: Vec<_> = heads.into_iter().map(am::ChangeHash::from).collect();
        self.committed(|doc| {
            let later = changes_after(doc, &heads);
            let mut result = Vec::new();
            for change in doc.get_changes(&since) {
                if !later.contains(&change.hash()) {
                    result.extend(change.clone().bytes().as_ref());
                }
            }
            result
        })
    }

    /// Applies all of the changes, or none if any of the data is damaged.
    pub fn apply_encoded_changes(&self, data: Vec<u8>) -> Result<(), DocError> {
        let mut doc = crate::lock::write(&self.0);
        match encoded_changes::decode(&data, doc.text_encoding()) {
            (_, Some(damage)) => Err(DocError::Internal(damage)),
            (changes, None) => apply_changes(&mut doc, changes),
        }
    }

    /// Applies the changes before any damage, and returns what's wrong with the rest.
    pub fn apply_changes_before_damage(&self, data: Vec<u8>) -> Result<Option<String>, DocError> {
        let mut doc = crate::lock::write(&self.0);
        let (changes, damage) = encoded_changes::decode(&data, doc.text_encoding());
        apply_changes(&mut doc, changes)?;
        Ok(damage.map(|error| error.to_string()))
    }
}

fn apply_changes(doc: &mut am::AutoCommit, changes: Vec<am::Change>) -> Result<(), DocError> {
    doc.reset_diff_cursor();
    restore_on_failure(doc, |doc| doc.apply_changes(changes))?;
    Ok(())
}

/// The changes that the version at `heads` doesn't have.
fn changes_after(doc: &mut am::AutoCommit, heads: &[am::ChangeHash]) -> HashSet<am::ChangeHash> {
    doc.get_changes_meta(heads)
        .iter()
        .map(|change| change.hash)
        .collect()
}

fn put_value(
    doc: &mut am::AutoCommit,
    obj: &am::ObjId,
    prop: am::Prop,
    value: HydratedValue,
    insert: bool,
) -> Result<Option<ObjId>, DocError> {
    match value {
        HydratedValue::Scalar { value } => {
            match prop {
                am::Prop::Seq(index) if insert => doc.insert(obj, index, value)?,
                prop => doc.put(obj, prop, value)?,
            }
            Ok(None)
        }
        value => {
            let value = value.into_hydrate(doc.text_encoding());
            Ok(Some(
                doc.batch_create_object(obj, prop, &value, insert)?.into(),
            ))
        }
    }
}

fn assert_map<R: am::ReadDoc>(doc: &R, obj: &am::ObjId) -> Result<(), DocError> {
    match doc.object_type(obj)? {
        am::ObjType::Map | am::ObjType::Table => Ok(()),
        _ => Err(DocError::WrongObjectType),
    }
}

fn assert_list<R: am::ReadDoc>(doc: &R, obj: &am::ObjId) -> Result<(), DocError> {
    match doc.object_type(obj)? {
        am::ObjType::List => Ok(()),
        _ => Err(DocError::WrongObjectType),
    }
}

/// Checks that an object is a list or text. Reading a text element by index returns a character as a string
/// scalar, or a block marker as its map. Indexes in text count in the document's text encoding.
fn assert_sequence<R: am::ReadDoc>(doc: &R, obj: &am::ObjId) -> Result<(), DocError> {
    match doc.object_type(obj)? {
        am::ObjType::List | am::ObjType::Text => Ok(()),
        _ => Err(DocError::WrongObjectType),
    }
}

fn assert_text<R: am::ReadDoc>(doc: &R, obj: &am::ObjId) -> Result<(), DocError> {
    match doc.object_type(obj)? {
        am::ObjType::Text => Ok(()),
        _ => Err(DocError::WrongObjectType),
    }
}

/// Checks that the element at `index` in a text object is a block marker. The core's `join_block`
/// deletes whatever element is at the index, so without this check it would delete a character.
fn assert_block(doc: &am::AutoCommit, text: &am::ObjId, index: u64) -> Result<(), DocError> {
    assert_boundary(doc, text, index)?;
    match doc.get(text, to_index(index))? {
        Some((am::Value::Object(am::ObjType::Map), _)) => Ok(()),
        Some(_) => Err(DocError::WrongObjectType),
        None => Err(DocError::InvalidIndex(index)),
    }
}

/// Checks that `index` isn't inside an element that takes more than one unit in the text encoding. The core edits
/// from the next element instead, which would change text outside the range that was asked for. This happens in every
/// encoding: text written by grapheme cluster has elements of several scalars, whatever encoding reads it.
fn assert_boundary(doc: &am::AutoCommit, text: &am::ObjId, index: u64) -> Result<(), DocError> {
    if index == 0 || index >= doc.length(text) as u64 {
        return Ok(());
    }
    // A cursor points at the element covering a position, so its position is that element's start.
    let cursor = doc.get_cursor(text, to_index(index), None)?;
    if doc.get_cursor_position(text, &cursor, None)? as u64 == index {
        Ok(())
    } else {
        Err(DocError::InsideCharacter(index))
    }
}

fn block_value<R: am::ReadDoc>(
    doc: &R,
    text: &am::ObjId,
    index: u64,
    heads: Option<&[am::ChangeHash]>,
) -> Result<Option<Vec<HydratedField>>, DocError> {
    let element = match heads {
        Some(heads) => doc.get_at(text, to_index(index), heads)?,
        None => doc.get(text, to_index(index))?,
    };
    let Some((am::Value::Object(am::ObjType::Map), id)) = element else {
        return Ok(None);
    };
    match doc.hydrate(&id, heads.map(Into::into))? {
        am::hydrate::Value::Map(map) => Ok(Some(hydrated_map(&map))),
        _ => Ok(None),
    }
}

impl From<am::error::UpdateObjectError> for DocError {
    fn from(value: am::error::UpdateObjectError) -> Self {
        match value {
            am::error::UpdateObjectError::ChangeType => DocError::WrongObjectType,
            am::error::UpdateObjectError::Automerge(e) => e.into(),
        }
    }
}

/// Checks that an object is a list or text, and returns whether it's text.
fn is_text<R: am::ReadDoc>(doc: &R, obj: &am::ObjId) -> Result<bool, DocError> {
    match doc.object_type(obj)? {
        am::ObjType::List => Ok(false),
        am::ObjType::Text => Ok(true),
        _ => Err(DocError::WrongObjectType),
    }
}

fn get_element(
    doc: &am::AutoCommit,
    obj: &am::ObjId,
    index: usize,
    heads: Option<&[am::ChangeHash]>,
) -> Result<Option<(am::Value<'static>, am::ObjId)>, DocError> {
    let element = match heads {
        Some(heads) => doc.get_at(obj, index, heads)?,
        None => doc.get(obj, index)?,
    };
    Ok(element.map(|(value, id)| (value.into_owned(), id)))
}

/// Every value at a key or index, oldest first. The last is the one that `get` returns.
fn candidates(
    doc: &am::AutoCommit,
    obj: &am::ObjId,
    prop: am::Prop,
    heads: Option<Vec<ChangeHash>>,
) -> Result<Vec<Candidate>, DocError> {
    let values = match heads {
        Some(heads) => {
            let heads = heads
                .into_iter()
                .map(am::ChangeHash::from)
                .collect::<Vec<_>>();
            doc.get_all_at(obj, prop, &heads)?
        }
        None => doc.get_all(obj, prop)?,
    };
    Ok(values
        .into_iter()
        .filter_map(|(value, id)| Candidate::from_value(value, id))
        .collect())
}

/// Reads the IDs of the elements that overlap `start..end`, in order. Each element of text is one Unicode scalar or
/// block marker. Text positions count in the document's text encoding, so a range that starts inside a scalar
/// includes that scalar.
fn element_ids(
    doc: &am::AutoCommit,
    obj: &am::ObjId,
    start: u64,
    end: u64,
    heads: Option<&[am::ChangeHash]>,
) -> Result<Vec<ElementId>, DocError> {
    let text = is_text(doc, obj)?;
    let length = match heads {
        Some(heads) => doc.length_at(obj, heads),
        None => doc.length(obj),
    };
    // Clamp before converting, so bounds past `usize` on 32-bit targets don't wrap.
    let end = end.min(length as u64);
    if start >= end {
        return Ok(Vec::new());
    }
    let end = end as usize;
    let mut index = start as usize;
    if text && index > 0 {
        // A cursor points at the element covering a position, so its position is that element's start.
        let cursor = doc.get_cursor(obj, index, heads.map(Into::into))?;
        index = doc.get_cursor_position(obj, &cursor, heads.map(Into::into))?;
    }
    let encoding = doc.text_encoding();
    let mut ids = Vec::new();
    while index < end {
        let Some((value, id)) = get_element(doc, obj, index, heads)? else {
            break;
        };
        ids.extend(ElementId::from_exid(obj, &id));
        index += if text {
            text_width(&value, encoding)
        } else {
            1
        };
    }
    Ok(ids)
}

/// The number of units a text element takes in the text encoding. As in the core, a character counts by its own
/// encoding, and a block marker as the object replacement character.
fn text_width(value: &am::Value<'_>, encoding: am::TextEncoding) -> usize {
    let string = match value {
        am::Value::Scalar(scalar) => match scalar.as_ref() {
            am::ScalarValue::Str(string) => string.as_str(),
            _ => "\u{fffc}",
        },
        am::Value::Object(_) => "\u{fffc}",
    };
    match encoding {
        am::TextEncoding::UnicodeCodePoint => string.chars().count(),
        am::TextEncoding::Utf8CodeUnit => string.len(),
        am::TextEncoding::Utf16CodeUnit => string.encode_utf16().count(),
        // An element is one code point, which is one grapheme on its own.
        am::TextEncoding::GraphemeCluster => 1,
    }
}

/// Finds an element's position, or `None` if the object doesn't hold it: it belongs to another object, was
/// deleted, or didn't exist yet at `heads`.
fn element_position(
    doc: &am::AutoCommit,
    obj: &am::ObjId,
    id: ElementId,
    heads: Option<&[am::ChangeHash]>,
) -> Result<Option<u64>, DocError> {
    is_text(doc, obj)?;
    let (element_obj, actor, counter) = id.into_parts();
    // The core panics when it resolves a cursor against another object, so check the object first. `ObjId`
    // equality compares actors, not their indexes, which can change as actors arrive.
    if element_obj != *obj {
        return Ok(None);
    }
    // A cursor is attached to an element's ID, written `counter@actor`.
    let cursor = am::Cursor::try_from(format!("{counter}@{actor}").as_str())?;
    // A deleted element's cursor resolves to the position after it, so check that the element there is this one.
    let index = match doc.get_cursor_position(obj, &cursor, heads.map(Into::into)) {
        Ok(index) => index,
        Err(am::AutomergeError::InvalidCursor(_)) => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    Ok(match get_element(doc, obj, index, heads)? {
        Some((_, am::ObjId::Id(found_counter, found_actor, _)))
            if found_counter == counter && found_actor == actor =>
        {
            Some(index as u64)
        }
        _ => None,
    })
}
