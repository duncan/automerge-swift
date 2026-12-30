# ``Automerge``

Edit a shared document offline and merge changes when devices reconnect.

## Overview

An Automerge document holds nested maps, lists, editable text and counters. Start with a shopping list containing Milk and Eggs. The laptop inserts Bread at the front while the phone removes the first item. The phone removed Milk, so Bread survives. Run `scripts/run-example Groceries` from the package root and follow <doc:Quickstart> to save and reopen the result.

```swift
import Automerge

let phone = Document()
let start = try phone.change { edit in
    try edit.makeList("groceries", ["Milk", "Eggs"])
}
let groceries = start.result
let original = phone.snapshot

let laptop = original.fork()
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }
try phone.change { try $0.remove(at: 0, from: groceries) }

try phone.merge(laptop.snapshot)
try laptop.merge(phone.snapshot)
print("Same history:", phone.heads == laptop.heads)  // true

func items(in snapshot: Snapshot) throws -> [String] {
    try snapshot.values(in: groceries).compactMap(\.stringValue)
}

print("Before:", try items(in: original))       // ["Milk", "Eggs"]
print("After:", try items(in: phone.snapshot))  // ["Bread", "Eggs"]
```

- A ``Document`` is the mutable copy that one Swift actor owns. It isn’t `Sendable`.
- A ``Transaction`` groups edits into a change. The closure above returns the list’s ID in `start.result`. The corresponding `start.event` describes what changed.
- A ``Snapshot`` holds one immutable version. Pass it between actors or fork it to edit independently. See ``DocumentReader`` for reads shared by snapshots and transactions.

Copies agree once they have the same changes. All those changes remain in the history. When two people set the same key concurrently, you see one value by default and can inspect the others. See <doc:ChangesAndHistory>.

Use [AutomergeCodable](https://github.com/duncan/automerge-swift/blob/main/Sources/AutomergeCodable/AutomergeCodable.docc/AutomergeCodable.md) for your own Swift models. The [Rust core](https://github.com/automerge/automerge) uses the same document format across Automerge libraries.

## Topics

### Essentials

- <doc:Quickstart>
- <doc:EditingSafely>
- ``Document``
- ``Snapshot``
- ``Transaction``
- ``DocumentReader``

### Values

- ``Value``
- ``AutomergeValue``
- ``ScalarValue``
- ``Candidate``
- ``OperationID``

### Objects

- ``ObjectID``
- ``MapID``
- ``ListID``
- ``TextID``
- ``AnyObjectID``

### Rich text

- <doc:EditingText>
- ``Span``
- ``Mark``
- ``MarkExpansion``
- ``TextEncoding``

### Places in lists and text

- ``Cursor``
- ``CursorBias``
- ``ElementID``

### History

- <doc:ChangesAndHistory>
- ``Heads``
- ``ChangeHash``
- ``ChangeMetadata``
- ``Change``
- ``ChangeOperation``
- ``ActorID``
- ``AuthorID``
- ``DocumentStatistics``

### Following changes

- ``ChangeEvent``
- ``Committed``
- ``Patch``
- ``PathElement``
- ``Prop``

### Syncing

- <doc:Sync>
- ``SyncState``

### Sharing

- <doc:AutomergeDataType>

### Errors

- ``AutomergeError``
