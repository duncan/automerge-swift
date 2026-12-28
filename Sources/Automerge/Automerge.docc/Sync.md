# Sync

Bring two copies of a document up to date over a reliable, ordered connection.

Run `scripts/run-example Sync` from the package root. This repeats <doc:Quickstart> using messages. Both devices run in one program so you can see both sides of the exchange.

## Make an edit on each device

```swift
import Automerge

let phone = Document()
let groceries = try phone.change { try $0.makeList("groceries", ["Milk", "Eggs"]) }.result
let laptop = phone.snapshot.fork()
try phone.change { try $0.remove(at: 0, from: groceries) }
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }
```

## Keep state for each peer

For each document, each device keeps one ``SyncState`` per peer. It tracks what the other device has acknowledged. If the phone also syncs with a tablet, give that connection its own state.

```swift
let onPhone = SyncState()
let onLaptop = SyncState()
```

## Deliver messages in both directions

Ask for a message when the connection opens, after local edits and after receiving a message. Send each message your document produces. Give incoming bytes to ``Document/receiveSyncMessage(_:from:)`` with the receiver’s state for that peer.

```swift
while true {
    let outbound = phone.syncMessage(for: onPhone)
    if let outbound {
        try laptop.receiveSyncMessage(outbound, from: onLaptop)
    }

    let reply = laptop.syncMessage(for: onLaptop)
    if let reply {
        try phone.receiveSyncMessage(reply, from: onPhone)
    }

    if outbound == nil && reply == nil { break }
}

print("Same history:", phone.heads == laptop.heads)  // true
print(try phone.snapshot.values(in: groceries).compactMap(\.stringValue))  // ["Bread", "Eggs"]
```

Here each message arrives immediately. The loop can stop when both sides return `nil` in the same round. On a network, `nil` from ``Document/syncMessage(for:)`` means there’s nothing to send right now. A reply can still be in flight. ``Document/isSynced(with:)`` tells you whether the peer has confirmed it has your changes.

If the connection drops, call ``SyncState/reset()`` before reusing that state. To resume later, save ``SyncState/encode()`` and load it with ``SyncState/init(bytes:)``. Save the document separately with ``Document/save()``.

## Sending changes yourself

If you already track the version each peer has, send ``Snapshot/encodedChanges(since:)`` relative to those heads and pass the bytes to ``Document/apply(_:)`` on the receiver. This is a separate way to exchange history. Keep these bytes separate from sync protocol messages.

A change waits for any earlier changes it needs. ``Document/missingChanges(for:)`` lists what’s missing. Waiting changes can arrive without advancing the heads or producing an event. Save the document after receiving them. Saving a snapshot or just the changes since the last heads would omit them.

If any of a batch is damaged or cut short, ``Document/apply(_:)`` throws and applies none of it, so you can ask for the batch again. To recover what you can from a file whose last write was interrupted, use ``Document/applyChangesBeforeDamage(_:)``. It also tells you what was wrong with the rest.
