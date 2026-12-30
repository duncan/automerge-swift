# Changes and history

See two edits combine in a title, inspect a conflict over a shop, and choose a value to keep.

Run `scripts/run-example History` from the package root. The Swift blocks below form one program.

## Keep a version

Create editable text for the title and keep a snapshot before anyone edits it.

```swift
import Automerge

let document = Document()
let title = try document.change { edit in
    try edit.makeText("title", "Groceries")
}.result
let before = document.snapshot
let laptop = before.fork()
```

Each stored change has a ``ChangeHash`` and records which changes it follows. A version’s ``Heads`` are the hashes of the changes that nothing else in that version follows. A merge can leave several heads.

You can keep just `before.heads` and recover the same version with `try document.snapshot(at: before.heads)`. An unknown version throws ``AutomergeError/unknownHeads``.

## Edit text and replace a string

The two devices edit different parts of the same text object. For the shop each device sets a single string. A string literal works directly. Wrap a Swift `String` variable with `.string(…)`.

```swift
let name = "Corner store"
try document.change { edit in
    try edit.append(" for Friday", to: title)
    try edit.set("shop", to: .string(name))
}
try laptop.change { try $0.insert("Weekend ", at: 0, in: title) }
try laptop.change { try $0.set("shop", to: "Market") }
```

To change the entire title while keeping its text ID, use `try edit.update(title, to: "Later")`. Setting the key to a string would replace the reference to the text object. See <doc:EditingText>.

## Watch a merge

A stored change records one piece of history. A ``ChangeEvent`` describes a transition between versions on this device. A local `change` returns a ``Committed`` with an `event`. A single `merge` returns one event even when it brings in several changes.

``Document/events()`` subscribes when you call it. It reports subsequent changes to the heads, with no replay. Read `event.snapshot` to see that exact version even if the document has advanced by the time you handle the event.

```swift
let events = document.events()
try document.merge(laptop.snapshot)
for await event in events {
    let incoming = try event.snapshot.changes(since: event.before)
    print("Changes received:", incoming.count)  // 2
    print("Before:", try before.string(of: title))         // Groceries
    print("Merged:", try event.snapshot.string(of: title)) // Weekend Groceries for Friday

    let shops = try event.snapshot.candidates("shop").compactMap { $0.value.stringValue }
    print("Choices:", shops.sorted())  // ["Corner store", "Market"]
    break
}
```

``Snapshot/changes(since:)`` lists changes in this version that the supplied version lacks. For the visible edits in this event, call `try event.patches()`. To find the change behind one value, pass a candidate’s ``Candidate/id`` to ``Snapshot/change(of:)``. To compare any two versions, use ``Snapshot/patches(from:)``. Apply each ``Patch`` in order. Its positions account for the patches before it.

## Resolve the conflict

Both edits to the title are visible. For `"shop"`, every copy with the same history shows the same winner through the subscript. ``DocumentReader/candidates(_:in:)`` gives you both values. After seeing both, write the one you want to keep. This resolves the conflict even when you choose the current winner.

```swift
try document.change { try $0.set("shop", to: "Market") }
print("Choices remaining:", try document.snapshot.candidates("shop").count)  // 1
```

The previous values remain in history.

## Look inside a change

A ``ChangeMetadata`` says who made a change and when. To see what the change did, get the ``Change`` and read its ``Change/operations()``. Each ``ChangeOperation`` names the object it edits, the key or element, and what it did there.

```swift
try document.change { edit in
    try edit.set("shop", to: "Bakery")
    try edit.set("people", to: 4)
}
if let hash = document.heads.hashes.first, let change = document.change(with: hash) {
    print("Operations:", change.operationCount)  // 2
    for operation in try change.operations() {
        if case let .key(key) = operation.place, case let .set(value) = operation.action {
            let kind = operation.predecessors.isEmpty ? "Added" : "Replaced"
            print(kind, key, value)  // Replaced shop, then Added people
        }
    }
}
```

Read changes from someone else the same way before you apply them. ``Change/changes(in:)`` throws if the data is damaged, as ``Document/apply(_:)`` does. To see the effect on your document, apply the data to a fork and read the event’s patches.

```swift
try laptop.change { try $0.append(" morning", to: title) }
let received = try laptop.snapshot.encodedChanges(since: document.heads)

let changes = try Change.changes(in: received)
print("Offered:", changes.count)  // 1
let preview = try document.snapshot.fork().apply(received).patches()
print("Patches:", preview.count)  // 1

try document.apply(received)
```

## Authors and actors

An Automerge ``ActorID`` identifies the source of a sequence of changes. Swift actors isolate access to state in your program. Let Automerge choose its own IDs. A fork gets a new actor ID.

An ``AuthorID`` identifies a person or app across devices. Pass the same opaque ID, such as `AuthorID(uuid: person.id)`, when creating or loading their documents. A fork inherits the author. Changing ``Document/author`` starts a new actor.

Author IDs in history are permanent and visible to every peer. Keep names and email addresses out of them. The file records attribution for past changes. Your app supplies the author for future edits each time it opens the file.

Use ``ChangeMetadata/author`` or ``Document/author(of:)`` to find the author of any change. Only the actor’s first change stores it directly in ``Change/recordedAuthor``. The timestamp is optional. Pass `at: nil` for an undated change. Automerge reserves zero seconds since 1970 for an absent date.

## Share a document without its content

To show someone a problem in a private document, send them an anonymized copy. It has the same structure and history with other keys, text and values.

```swift
let copy = try document.snapshot.anonymized()
let report = copy.save()
print("Same number of changes:", try copy.snapshot.changes().count == document.snapshot.changes().count)  // true
```

The copy still shows the length of each word and key, the order of the edits and how many actors made them. Text that isn’t ASCII, and map keys, are easier to work out than the rest. See ``Snapshot/anonymized()`` for what stays, and look at the copy before you share it.
