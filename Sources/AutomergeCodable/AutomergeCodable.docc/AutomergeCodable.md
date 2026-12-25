# ``AutomergeCodable``

Store Swift models in an Automerge document and merge edits made while a form is open.

## Overview

Add the `Automerge` and `AutomergeCodable` products to your target. Run `scripts/run-example Trip` from the package root to try the following blocks as one program.

### Choose how each field merges

```swift
import Automerge
import AutomergeCodable

struct Stop: Codable {
    let id: String
    var place: String
}

struct Trip: Codable {
    var title: String
    var notes: AutomergeText
    var votes: Counter
    var stops: [Stop]
}
```

- A `String`, number or `Date` is a single value. If two people replace it concurrently, every copy with the same changes shows the same winner.
- ``AutomergeText`` lets people edit different parts of the notes together.
- ``Counter`` combines increments. Here each vote counts, even when two devices vote offline.

For shared list records, encode a unique, stable, non-null scalar field named `id`. A string works. A nested object doesn’t qualify. The encoded key matters, regardless of `Identifiable` conformance. Automerge uses it to find a stop even after an insertion shifts its index.

Without an ID, matching uses the whole value. After someone edits a record and inserts another nearby, a concurrent edit can land on the wrong record. Wrap editable text in a record with an ID too. Moving an existing element by removing and reinserting it loses concurrent edits to that element.

### Write the trip

> Important: Encoding a whole map removes keys the encoded value omits, including fields your model doesn’t know about. If you own just one key, encode to that key instead, for example `try edit.encode(trip, to: "trip")`.

This example owns the whole root map. Encoding compares the model with the map and changes only what differs.

```swift
let document = Document()
let trip = Trip(title: "Portugal", notes: "Pack light", votes: 0,
                stops: [Stop(id: "1", place: "Porto")])
try document.change { try $0.encode(trip) }
```

### Open a draft

Keep the snapshot you decoded from, or just its heads. Add a vote and edit the notes.

```swift
let base = document.snapshot
var draft = try base.decode(Trip.self)
draft.votes += 1
draft.notes.value += ". Bring a jacket."
```

While the form is open, someone on another device adds two votes.

```swift
let other = base.fork()
try other.change { try $0.increment("votes", by: 2) }
try document.merge(other.snapshot)
```

### Save what the person changed

Encoding the draft directly into the current map would set the vote total to one. Passing `changedFrom: base.heads` compares the draft with the version the person saw. The local change is an increment of one, which merges with the two incoming votes.

```swift
try document.encode(draft, changedFrom: base.heads)
let saved = try document.snapshot.decode(Trip.self)
print(saved.votes.value)  // 3
print(saved.notes.value)  // Pack light. Bring a jacket.
```

### When a type changes

By default, encoding a string where there was a number replaces it. Encoding a list where there was a map throws a ``TypeChangeError`` because replacing the map would discard other people’s edits to it. Choose a different ``TypeChanges`` policy to allow more or fewer replacements.

## Topics

### Values

- ``AutomergeText``
- ``Counter``

### Type changes

- ``TypeChanges``
- ``TypeChangeError``
