# ``AutomergeCodable``

Store your own `Codable` types in Automerge documents.

## Overview

Encode a value inside a change, and decode it from a snapshot:

```swift
import Automerge
import AutomergeCodable

struct Stop: Codable {
    var id: String
    var place: String
}

struct Trip: Codable {
    var title: String
    var notes: AutomergeText
    var votes: Counter
    var stops: [Stop]
}

let document = Document()
var trip = Trip(title: "Lisbon", notes: "Pack light", votes: 0, stops: [Stop(id: "1", place: "Porto")])
try document.change { try $0.encode(trip) }

trip = try document.snapshot.decode(Trip.self)
```

Encoding compares the value with the document and makes only the edits that differ. Keys that the value doesn't have are removed, so two apps that share a document need types with the same properties. You can also encode to and decode from one key, map or list element.

### Choose types that merge

When two people change the same property, its type decides what happens:

- Changes to a `String`, a number or a `Date` don't combine. Every copy picks the same one of the two values.
- ``AutomergeText`` keeps both people's edits.
- ``Counter`` adds up both people's additions.
- A list keeps both people's insertions and removals. Elements that encode a field named `id` are matched by it, whether or not the type is `Identifiable`, so edits to an element merge even if it has moved because of insertions before it. Other elements are matched by their whole value, so give the records in a shared list an `id`. Without one, a record that changed can't be told from a new one, and an insertion nearby can put someone else's edit on the wrong record. An element that you move is removed and inserted again, which loses edits that others make to it at the same time.

Don't put ``AutomergeText`` directly in a list. If two people edit the same element, their edits might not merge, because the text no longer matches. Put it in an element with an `id` instead.

### Encode a value that you've held on to

Encoding makes the document match your value. If changes arrived after you decoded it, that would undo them. Keep the heads that the value came from, and your changes merge with the ones that arrived:

```swift
let heads = document.heads
var trip = try document.snapshot.decode(Trip.self)
// Later, after the person has edited it and other changes have arrived:
try document.encode(trip, changedFrom: heads)
```

### When a type changes

Encoding a string where there was a number replaces it. Encoding a list where there was a map throws a ``TypeChangeError``, because replacing the map would discard other people's edits to it. Pass a different ``TypeChanges`` to allow more or less.

## Topics

### Values

- ``AutomergeText``
- ``Counter``

### Type changes

- ``TypeChanges``
- ``TypeChangeError``
