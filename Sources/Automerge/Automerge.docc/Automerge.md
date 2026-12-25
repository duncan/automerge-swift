# ``Automerge``

Store data that people can change on their own devices, at the same time, and merge without a server.

## Overview

An Automerge document holds nested maps, lists, text and counters. Each copy of a document can change on its own. When copies merge, everyone's changes are kept, and every copy ends up the same. Documents don't depend on a network or a server: you save them as data, and send that data however you like.

Three types do most of the work:

- A ``Document`` is one copy of a document that you change. It isn't `Sendable`, so one actor owns it.
- A ``Snapshot`` is one version of a document. It never changes, it's cheap to make, and any thread can read it.
- A ``Transaction`` is the only way to edit. Its edits become one change, or none do.

```swift
let document = Document()
let colors = try document.change { edit in
    try edit.makeList("colors", ["blue", "red"])
}.result

let other = document.snapshot.fork()
try other.change { try $0.insert("green", at: 0, in: colors) }
try document.change { try $0.remove(at: 0, from: colors) }

try document.merge(other.snapshot)
try document.snapshot.contents()  // ["colors": ["green", "red"]]
```

The core is written in [Rust](https://github.com/automerge/automerge), and documents have the same format in every Automerge library.

## Topics

### Essentials

- <doc:Quickstart>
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
- ``ActorID``
- ``AuthorID``
- ``DocumentStatistics``

### Following changes

- ``DocumentChange``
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
