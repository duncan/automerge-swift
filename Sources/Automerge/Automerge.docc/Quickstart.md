# Quickstart

Make two offline edits to a shopping list, merge them, then save and reopen the document.

Run `scripts/run-example Groceries` from the package root on a Mac. The Swift blocks below form one program.

## Start with one list

A new ``Document`` contains an empty map. Like a Swift dictionary, it stores values under keys. Put a list under the key `"groceries"` in this root map.

```swift
import Automerge

let phone = Document()
let start = try phone.change { edit in
    try edit.makeList("groceries", ["Milk", "Eggs"])
}
let groceries = start.result
let original = phone.snapshot
```

``Document/change(message:at:_:)`` gives the closure a ``Transaction``. Its edits become one change when the closure returns. If the closure throws, all its edits roll back. See <doc:EditingSafely> to handle a failed edit or keep a transaction open.

The return value, ``Committed``, has two parts. `result` is what your closure returned, here a ``ListID``. `event` describes what changed. The ID names this particular list in every copy of the document. Replacing the list with a new one under the same key would give it a new ID.

## Edit offline

`Document` is a class. Writing `let laptop = phone` would give you two names for the same document. Instead, take a ``Snapshot`` and call ``Snapshot/fork()`` to get an independent copy with the same history. Creating another empty document and filling it with the same strings would create unrelated lists.

```swift
let laptop = original.fork()
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }
try phone.change { try $0.remove(at: 0, from: groceries) }
```

Both edits use position zero. The phone removes the item it saw there, Milk. The laptop inserts a new item, Bread, before Milk. That’s why Bread survives the removal.

## Exchange changes

``Document/merge(_:)`` updates only the receiving document. After the first merge the laptop still has Milk. Send the combined history back so both devices have the same version. The ``Heads`` identify that version.

```swift
try phone.merge(laptop.snapshot)
try laptop.merge(phone.snapshot)
print("Same history:", phone.heads == laptop.heads)  // true
```

## Read a version

The original snapshot still shows the list before either edit. A snapshot is `Sendable`, so you can also pass it to another Swift actor. See ``DocumentReader`` for all the reads that snapshots and transactions share. A transaction also sees its own uncommitted edits.

```swift
func items(in snapshot: Snapshot) throws -> [String] {
    try snapshot.values(in: groceries).compactMap(\.stringValue)
}

print("Before:", try items(in: original))       // ["Milk", "Eggs"]
print("After:", try items(in: phone.snapshot))  // ["Bread", "Eggs"]
```

Each ``Value`` is either an object ID or a ``ScalarValue`` such as a string, Boolean or number. This list contains only strings. `compactMap` would skip anything else.

For a detached tree of values, use `try snapshot.contents()`. It returns an ``AutomergeValue`` for each root key. This view leaves out text formatting, history and alternative values in conflicts. Use `save()` for storage.

## Save and reopen

``Document/save()`` returns the whole document as `Data`. Your app chooses where to store it. On the next launch, look up the list by key and use its ID to keep editing.

```swift
let data = phone.save()
let reopened = try Document(data)

if let list = try reopened.snapshot["groceries"]?.listID {
    try reopened.change { try $0.append("Tea", to: list) }
    print("Reopened:", try reopened.snapshot.values(in: list).compactMap(\.stringValue))
}
```

The subscript returns `nil` for a missing key, and `listID` returns `nil` for a value of another kind. If two people assign different values to the same key, the subscript shows one consistent choice. See <doc:ChangesAndHistory> to read all the candidates.

``Snapshot/save()`` saves just that version and its history. Use the document’s `save()` to include changes that arrived out of order and are still waiting for earlier ones. See <doc:Sync> for exchanging changes over a network.
