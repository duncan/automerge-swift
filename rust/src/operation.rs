//! The operations inside a change.

use std::panic::{catch_unwind, AssertUnwindSafe};

use automerge as am;

use crate::change::DecodeChangeError;
use crate::obj_id::object_id_from_operation;
use crate::{ActorId, ObjId, ScalarValue, Value};

pub struct OperationId {
    pub actor: ActorId,
    pub counter: u64,
}

impl From<&am::legacy::OpId> for OperationId {
    fn from(id: &am::legacy::OpId) -> Self {
        OperationId {
            actor: id.actor().into(),
            counter: id.counter(),
        }
    }
}

pub struct EncodedOperation {
    pub counter: u64,
    pub obj: ObjId,
    pub place: OperationPlace,
    pub action: OperationAction,
    pub predecessors: Vec<OperationId>,
}

pub enum OperationPlace {
    Key { key: String },
    Element { id: OperationId },
    Insertion { after: Option<OperationId> },
}

pub enum OperationAction {
    Set {
        value: Value,
    },
    Delete,
    Increment {
        by: i64,
    },
    BeginMark {
        name: String,
        value: ScalarValue,
        expand: bool,
    },
    EndMark {
        expand: bool,
    },
}

/// The operations in an encoded change, in order.
pub fn decode_operations(bytes: Vec<u8>) -> Result<Vec<EncodedOperation>, DecodeChangeError> {
    let change = am::Change::try_from(bytes.as_slice()).map_err(am::AutomergeError::from)?;
    operations(&change)
}

fn operations(change: &am::Change) -> Result<Vec<EncodedOperation>, DecodeChangeError> {
    // automerge checks each operation as it reads a change, except that the actors it names are in the change's list.
    // Decoding one that isn't panics.
    let decoded = catch_unwind(AssertUnwindSafe(|| change.decode()))
        .map_err(|_| invalid("an operation can't be decoded"))?;
    let actor = change.actor_id();
    (change.start_op().get()..)
        .zip(decoded.operations)
        .map(|(counter, op)| operation(actor, counter, op))
        .collect()
}

fn operation(
    actor: &am::ActorId,
    counter: u64,
    op: am::legacy::Op,
) -> Result<EncodedOperation, DecodeChangeError> {
    use am::legacy::{ElementId, Key, ObjectId, OpType};

    let object = |actor: &am::ActorId, counter| {
        object_id_from_operation(actor.into(), counter)
            .ok_or_else(|| invalid("an object's ID is out of range"))
    };
    Ok(EncodedOperation {
        counter,
        obj: match &op.obj {
            ObjectId::Root => crate::root(),
            ObjectId::Id(id) => object(id.actor(), id.counter())?,
        },
        place: match &op.key {
            Key::Map(key) => OperationPlace::Key {
                key: key.to_string(),
            },
            Key::Seq(element) if op.insert => OperationPlace::Insertion {
                after: element.as_opid().map(OperationId::from),
            },
            Key::Seq(ElementId::Id(id)) => OperationPlace::Element { id: id.into() },
            Key::Seq(ElementId::Head) => {
                return Err(invalid("an operation changes an element without naming it"))
            }
        },
        action: match op.action {
            OpType::Make(kind) => OperationAction::Set {
                value: Value::Object {
                    typ: kind.into(),
                    id: object(actor, counter)?,
                },
            },
            OpType::Put(value) => OperationAction::Set {
                value: Value::Scalar {
                    value: (&value).into(),
                },
            },
            OpType::Delete => OperationAction::Delete,
            OpType::Increment(by) => OperationAction::Increment { by },
            OpType::MarkBegin(mark) => OperationAction::BeginMark {
                name: mark.name.to_string(),
                value: (&mark.value).into(),
                expand: mark.expand,
            },
            OpType::MarkEnd(expand) => OperationAction::EndMark { expand },
        },
        predecessors: op.pred.iter().map(OperationId::from).collect(),
    })
}

fn invalid(reason: &str) -> DecodeChangeError {
    DecodeChangeError::InvalidOperation(reason.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use am::transaction::Transactable;

    /// A change that edits another actor's list, so that its operations name two actors.
    fn change_with_two_actors() -> am::Change {
        let mut doc = am::AutoCommit::new()
            .with_actor(am::ActorId::from([0xAA]))
            .unwrap();
        let list = doc.put_object(am::ROOT, "list", am::ObjType::List).unwrap();
        doc.insert(&list, 0, 1).unwrap();
        doc.commit();
        let mut other = doc.fork().with_actor(am::ActorId::from([0xBB])).unwrap();
        other.put(&list, 0, 2).unwrap();
        other.insert(&list, 1, "new").unwrap();
        other.commit();
        other.get_last_local_change().unwrap()
    }

    #[test]
    fn a_change_with_damaged_operations_is_an_error_and_not_a_panic() {
        let change = change_with_two_actors();
        assert_eq!(operations(&change).unwrap().len(), 2);

        // `Change::try_from` ignores the checksum, so these reach the operations.
        let mut undecodable = 0;
        for index in 0..change.raw_bytes().len() {
            for flip in [1, 2, 4] {
                let mut bytes = change.raw_bytes().to_vec();
                bytes[index] ^= flip;
                let Ok(damaged) = am::Change::try_from(bytes.as_slice()) else {
                    continue;
                };
                if let Err(DecodeChangeError::InvalidOperation(_)) = operations(&damaged) {
                    undecodable += 1;
                }
            }
        }
        assert!(undecodable > 0);
    }
}
