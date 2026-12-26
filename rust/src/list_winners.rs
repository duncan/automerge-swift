//! Works around automerge/automerge#1848: comparing two versions can give a losing value for a list item.
//!
//! When a change replaces one of an item's values and leaves several others, the core can report one that lost the
//! conflict, and the contents of that value if it's an object. The document itself shows the right value. The core
//! gets map keys right, and it numbers list items correctly, so this looks up each conflicted item it reports.
//!
//! Remove this when we pin a core release with the fix. The tests stay.

use std::collections::HashSet;

use automerge::{AutoCommit, ChangeHash, ObjId, Patch, PatchAction, ReadDoc, Value};

/// Makes each patch that sets a list item give the value that the item has at `after`.
///
/// `recursive` says whether the patches include the contents of nested objects.
pub(crate) fn correct(
    patches: Vec<Patch>,
    doc: &mut AutoCommit,
    after: &[ChangeHash],
    recursive: bool,
) -> Vec<Patch> {
    let mut corrected = Vec::with_capacity(patches.len());
    // Objects that lost, whose contents aren't in the document at `after`.
    let mut lost = HashSet::<ObjId>::new();
    for mut patch in patches {
        if !lost.is_empty()
            && (lost.contains(&patch.obj) || patch.path.iter().any(|(obj, _)| lost.contains(obj)))
        {
            continue;
        }
        let mut contents = Vec::new();
        // The core gets an item wrong only when it still has several values. Patches go through a list from its start,
        // so the index is also the item's position at `after`.
        if let PatchAction::PutSeq {
            index,
            value,
            conflict: true,
        } = &mut patch.action
        {
            if let Ok(Some((winner, id))) = doc.get_at(&patch.obj, *index, after) {
                if id != value.1 {
                    let winner = (winner.into_owned(), id);
                    let loser = std::mem::replace(value, winner.clone());
                    if matches!(loser.0, Value::Object(_)) {
                        lost.insert(loser.1);
                    }
                    if recursive && matches!(winner.0, Value::Object(_)) {
                        // Comparing with an empty document only adds values, so it doesn't have the bug.
                        contents = doc
                            .diff_obj(&winner.1, &[][..], after, true)
                            .unwrap_or_default();
                    }
                }
            }
        }
        corrected.push(patch);
        corrected.extend(contents);
    }
    corrected
}

#[cfg(test)]
mod tests {
    use super::*;
    use automerge::{hydrate, transaction::Transactable, ActorId, ObjType, ROOT};

    #[allow(deprecated)]
    fn with_actor(doc: AutoCommit, actor: u8) -> AutoCommit {
        doc.with_actor(ActorId::from([actor])).unwrap()
    }

    fn hydrated(doc: &AutoCommit, heads: &[ChangeHash]) -> hydrate::Value {
        doc.hydrate(ROOT, Some(heads.into())).unwrap()
    }

    /// Whether applying the patches to `before` gives `after`.
    fn leads_to_after(
        doc: &AutoCommit,
        patches: Vec<Patch>,
        before: &[ChangeHash],
        after: &[ChangeHash],
    ) -> bool {
        let mut value = hydrated(doc, before);
        value.apply_patches(doc.text_encoding(), patches).is_ok() && value == hydrated(doc, after)
    }

    struct Random(u64);

    impl Random {
        fn below(&mut self, limit: usize) -> usize {
            self.0 = self
                .0
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            (self.0 >> 33) as usize % limit
        }
    }

    fn edit(doc: &mut AutoCommit, list: &ObjId, random: &mut Random) {
        for _ in 0..=random.below(2) {
            let index = random.below(doc.length(list).max(1));
            let number = random.below(1000) as i64;
            if doc.length(list) == 0 {
                doc.insert(list, 0, number).unwrap();
                continue;
            }
            match random.below(8) {
                0 => doc.insert(list, index, number).unwrap(),
                1 => doc.delete(list, index).unwrap(),
                2 | 3 => {
                    let map = doc.put_object(list, index, ObjType::Map).unwrap();
                    doc.put(&map, "n", number).unwrap();
                    let inner = doc.put_object(&map, "l", ObjType::List).unwrap();
                    doc.insert(&inner, 0, number).unwrap();
                }
                4 => {
                    // Edit inside an object that's already there.
                    if let Some((Value::Object(ObjType::Map), map)) = doc.get(list, index).unwrap()
                    {
                        doc.put(&map, "n", number).unwrap();
                    }
                }
                _ => doc.put(list, index, number).unwrap(),
            }
        }
        doc.commit();
    }

    #[test]
    fn patches_between_random_versions_lead_from_one_to_the_other() {
        let (mut compared, mut wrong_in_core) = (0, 0);
        for seed in 0..400 {
            let mut random = Random(seed);
            let mut base = with_actor(AutoCommit::new(), 9);
            let list = base.put_object(ROOT, "list", ObjType::List).unwrap();
            for index in 0..3 {
                base.insert(&list, index, index as i64).unwrap();
            }
            let mut docs: Vec<_> = (1..=3u8)
                .map(|actor| with_actor(base.fork(), actor))
                .collect();
            let mut versions = vec![];
            for _ in 0..10 {
                let (at, from) = (random.below(3), random.below(3));
                if random.below(3) == 0 && at != from {
                    let mut other = docs[from].clone();
                    docs[at].merge(&mut other).unwrap();
                } else {
                    edit(&mut docs[at], &list, &mut random);
                }
                versions.push(docs[at].get_heads());
            }
            for doc in &mut docs {
                base.merge(doc).unwrap();
            }
            versions.push(base.get_heads());
            for _ in 0..12 {
                let before = versions[random.below(versions.len())].clone();
                let after = versions[random.below(versions.len())].clone();
                let patches = base.diff(&before, &after);
                compared += 1;
                if !leads_to_after(&base, patches.clone(), &before, &after) {
                    wrong_in_core += 1;
                }
                let corrected = correct(patches.clone(), &mut base, &after, true);
                assert!(
                    leads_to_after(&base, corrected.clone(), &before, &after),
                    "seed {seed}\ncore: {patches:#?}\ncorrected: {corrected:#?}\nbefore: {:?}\nafter: {:?}",
                    hydrated(&base, &before),
                    hydrated(&base, &after),
                );
            }
        }
        assert!(
            wrong_in_core > 0,
            "all {compared} comparisons are right without `correct`: the core has the fix, so remove it"
        );
    }
}
