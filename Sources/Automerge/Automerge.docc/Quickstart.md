# Quickstart

Make a document, change it, save it, and merge two copies.

## Make changes

``Document/change(message:at:_:)`` runs a closure that edits the document. Everything the closure does becomes one change. If it throws, the document stays as it was.

```swift
import Automerge

let document = Document()
let (title, tasks) = try document.change(message: "Start the list") { edit in
    try (edit.makeText("title", "Groceries"), edit.makeList("tasks", ["Milk", "Eggs"]))
}.result
```

`makeText` and `makeList` return IDs that you use to edit or read the text and the list. An ID stays the same in every copy of the document, and its type says what it names, so a text edit on a list doesn't compile.

Use text for words that people edit together, and a string for a value that someone replaces whole.

```swift
try document.change { edit in
    try edit.insert(" for Friday", at: 9, in: title)
    try edit.append("Bread", to: tasks)
    try edit.set("done", to: false)
}
```

If some edits can fail without the others, wrap them in ``Transaction/attempt(_:)``. To keep one change open across several calls, such as while someone types, use ``Document/begin()``.

## Read

Read a version of the document through a ``Snapshot``. It doesn't change when the document does, so you can pass it to another thread.

```swift
let snapshot = document.snapshot
try snapshot.string(of: title)    // "Groceries for Friday"
try snapshot["done"]?.boolValue   // false
try snapshot.contents(of: tasks)  // ["Milk", "Eggs", "Bread"]
```

A transaction reads the same way, and shows its own edits.

## Save and load

```swift
let data = document.save()
let loaded = try Document(data)
```

The data holds the document's whole history, and any changes that wait for others to arrive. ``Snapshot/save()`` writes just one version, such as an earlier one from ``Document/snapshot(at:)``. To save only what's new, keep the ``Document/heads`` you last saved and use ``Snapshot/encodedChanges(since:)``.

## Merge

Copies of a document can change separately and merge in any order. Start each copy from the same document, with ``Snapshot/fork()`` or by loading its data. Documents that you make separately don't share their objects, even if they look the same.

```swift
let laptop = document.snapshot.fork()
try laptop.change { try $0.append("Jam", to: tasks) }
try document.change { try $0.remove(at: 0, from: tasks) }

try document.merge(laptop.snapshot)
try document.snapshot.contents(of: tasks)  // ["Eggs", "Bread", "Jam"]
```

If two people set the same key at the same time, every copy picks the same one of the values. ``DocumentReader/candidates(_:in:)`` lists them all.
