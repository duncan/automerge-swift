use automerge as am;

use crate::ActorId;

#[derive(Debug, Clone)]
pub struct ObjId(Vec<u8>);

impl From<ObjId> for automerge::ObjId {
    fn from(value: ObjId) -> Self {
        // Can't fail: Swift's IDs hide their bytes, which only ever come from a valid automerge
        // object ID that this library converted, including the ones it reads with
        // `object_id_from_operation`.
        am::ObjId::try_from(value.0.as_slice()).unwrap()
    }
}

// automerge only uses an ObjId's actor index as a hint for finding the actor, and looks the actor
// up when the hint is wrong.
const NO_ACTOR_INDEX_HINT: usize = 0;

impl From<am::ObjId> for ObjId {
    fn from(value: am::ObjId) -> Self {
        // An object's ID is its counter and actor. automerge also carries the actor's index in the
        // document, but its `PartialEq` and `Hash` ignore it, and a merge can change it. Swift
        // compares and hashes the bytes, so they mustn't include it, or the same object can get
        // two unequal IDs.
        let id = match value {
            am::ObjId::Root => am::ObjId::Root,
            am::ObjId::Id(counter, actor, _) => am::ObjId::Id(counter, actor, NO_ACTOR_INDEX_HINT),
        };
        ObjId(id.to_bytes())
    }
}

pub fn root() -> ObjId {
    am::ROOT.into()
}

/// Writes an ID in Automerge's own form, which the JavaScript library also uses: `_root`, or
/// `counter@actor` for the operation that made the object.
pub fn object_id_to_string(id: ObjId) -> String {
    am::ObjId::from(id).to_string()
}

/// The ID of the object that an operation made, or `None` if no operation can have that counter.
/// The object doesn't have to exist.
pub fn object_id_from_operation(actor: ActorId, counter: u64) -> Option<ObjId> {
    // The numbers can come from anywhere. The core reads a counter of 0 as the root, whatever the
    // actor. It stores counters in 32 bits, so it panics when it looks up a larger one.
    if counter == 0 || u32::try_from(counter).is_err() {
        return None;
    }
    Some(am::ObjId::Id(counter, actor.into(), NO_ACTOR_INDEX_HINT).into())
}

uniffi::custom_newtype!(ObjId, Vec<u8>);

#[cfg(test)]
mod tests {
    use super::*;
    use am::transaction::Transactable;
    use am::{AutoCommit, ReadDoc};

    #[test]
    fn ids_of_the_same_object_have_the_same_bytes_after_a_merge_moves_its_actor() {
        // The fork's actor sorts first, so merging it moves the document's actor from index 0 to 1.
        let mut doc = AutoCommit::new()
            .with_actor(am::ActorId::from([0xFF; 16]))
            .unwrap();
        let text = doc.put_object(am::ROOT, "text", am::ObjType::Text).unwrap();
        let mut fork = doc
            .fork()
            .with_actor(am::ActorId::from([0x00; 16]))
            .unwrap();
        fork.splice_text(&text, 0, 0, "hello").unwrap();
        doc.merge(&mut fork).unwrap();
        let (_, text_after_merge) = doc.get(am::ROOT, "text").unwrap().unwrap();

        assert_ne!(text.to_bytes(), text_after_merge.to_bytes());
        assert_eq!(ObjId::from(text.clone()).0, ObjId::from(text_after_merge).0);

        // The bytes still find the object, although its actor is no longer at index 0.
        let id = am::ObjId::from(ObjId::from(text));
        assert_eq!(doc.text(&id).unwrap(), "hello");
        assert_eq!(fork.text(&id).unwrap(), "hello");
    }

    #[test]
    fn an_id_survives_as_its_operation() {
        let mut doc = AutoCommit::new()
            .with_actor(am::ActorId::from([0xAB, 0x0C]))
            .unwrap();
        let text = doc.put_object(am::ROOT, "text", am::ObjType::Text).unwrap();
        let id = object_id_from_operation(doc.get_actor().into(), 1).unwrap();
        assert_eq!(object_id_to_string(id.clone()), "1@ab0c");
        assert_eq!(id.0, ObjId::from(text).0);
        assert_eq!(object_id_to_string(root()), "_root");
    }

    #[test]
    fn counters_that_the_core_cannot_look_up_are_refused() {
        let actor = || ActorId::from(&am::ActorId::from([0xAA]));
        assert!(object_id_from_operation(actor(), 0).is_none());
        assert!(object_id_from_operation(actor(), u32::MAX as u64).is_some());
        assert!(object_id_from_operation(actor(), u32::MAX as u64 + 1).is_none());
    }

    #[test]
    fn root_bytes_are_unchanged() {
        assert_eq!(ObjId::from(am::ROOT).0, am::ROOT.to_bytes());
    }
}
