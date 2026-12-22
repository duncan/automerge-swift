use automerge as am;

use crate::{ActorId, Value};

/// One of the values at a key or index, with the operation that wrote it.
pub struct Candidate {
    pub actor: ActorId,
    pub counter: u64,
    pub value: Value,
}

impl Candidate {
    pub(crate) fn from_value(value: am::Value<'_>, id: am::ObjId) -> Option<Self> {
        let am::ObjId::Id(counter, actor, _) = &id else {
            return None;
        };
        Some(Candidate {
            actor: actor.into(),
            counter: *counter,
            value: (value, id).into(),
        })
    }
}
