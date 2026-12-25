import Automerge

// Two copies of one list, with an offline edit on each.
let phone = Document()
let groceries = try phone.change { try $0.makeList("groceries", ["Milk", "Eggs"]) }.result
let laptop = phone.snapshot.fork()
try phone.change { try $0.remove(at: 0, from: groceries) }
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }

// Each device keeps its own session state for this document and peer.
let onPhone = SyncState()
let onLaptop = SyncState()

// This loop delivers every message immediately, in order.
// In an app your transport takes each message to the other device.
while true {
    let outbound = phone.syncMessage(for: onPhone)
    if let outbound {
        try laptop.receiveSyncMessage(outbound, from: onLaptop)
    }

    let reply = laptop.syncMessage(for: onLaptop)
    if let reply {
        try phone.receiveSyncMessage(reply, from: onPhone)
    }

    // With immediate delivery, there are no messages still in flight.
    if outbound == nil && reply == nil { break }
}

print("Same history:", phone.heads == laptop.heads)  // true
print(try phone.snapshot.values(in: groceries).compactMap(\.stringValue))  // ["Bread", "Eggs"]
