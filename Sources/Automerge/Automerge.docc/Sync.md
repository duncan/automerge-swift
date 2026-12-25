# Sync

Bring two copies of a document up to date by exchanging messages.

## Overview

Keep a ``SyncState`` for each peer that a document syncs with. It tracks what the peer has, so that messages carry only what it's missing. Messages have to arrive in order.

Send what ``Document/syncMessage(for:)`` returns until it returns `nil`. Pass what you receive to ``Document/receiveSyncMessage(_:from:)``, then see whether there's a message to send back. The copies match when neither side has a message.

```swift
let (here, there) = (SyncState(), SyncState())
var isDone = false
while !isDone {
    isDone = true
    if let message = document.syncMessage(for: here) {
        try other.receiveSyncMessage(message, from: there)
        isDone = false
    }
    if let message = other.syncMessage(for: there) {
        try document.receiveSyncMessage(message, from: here)
        isDone = false
    }
}
```

``Document/isSynced(with:)`` says whether a peer has confirmed that it has everything.

If a connection drops, call ``SyncState/reset()`` before you sync again. To pick up later where you left off, save ``SyncState/encode()``.

## Sending changes yourself

If you have your own way to track what each peer has, send ``Snapshot/encodedChanges(since:)`` and pass it to ``Document/apply(_:)``. Changes can arrive in any order: the document holds a change back until it has the ones before it. ``Document/missingChanges(for:)`` lists the ones it's waiting for.
