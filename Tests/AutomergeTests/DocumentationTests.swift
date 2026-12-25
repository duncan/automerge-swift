import Automerge
import Testing

// scripts/ci/examples.sh checks the Swift blocks themselves. Check the outcomes here.

private func offlineEdits() throws -> (phone: Document, laptop: Document, original: Snapshot, list: ListID) {
    let phone = Document()
    let list = try phone.change { try $0.makeList("groceries", ["Milk", "Eggs"]) }.result
    let original = phone.snapshot
    let laptop = original.fork()
    try laptop.change { try $0.insert("Bread", at: 0, in: list) }
    try phone.change { try $0.remove(at: 0, from: list) }
    return (phone, laptop, original, list)
}

@Test func quickstartExample() throws {
    let (phone, laptop, original, list) = try offlineEdits()
    try phone.merge(laptop.snapshot)
    #expect(try laptop.snapshot.contents(of: list) == ["Bread", "Milk", "Eggs"])
    #expect(phone.heads != laptop.heads)

    try laptop.merge(phone.snapshot)
    #expect(phone.heads == laptop.heads)
    #expect(try original.contents(of: list) == ["Milk", "Eggs"])
    #expect(try phone.snapshot.contents(of: list) == ["Bread", "Eggs"])

    let reopened = try Document(phone.save())
    let savedList = try #require(try reopened.snapshot["groceries"]?.listID)
    #expect(savedList == list)
    try reopened.change { try $0.append("Tea", to: savedList) }
    #expect(try reopened.snapshot.values(in: savedList).compactMap(\.stringValue) == ["Bread", "Eggs", "Tea"])
}

@Test func syncExample() throws {
    let (phone, laptop, _, list) = try offlineEdits()
    let onPhone = SyncState()
    let onLaptop = SyncState()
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
    #expect(phone.heads == laptop.heads)
    #expect(try phone.snapshot.contents(of: list) == ["Bread", "Eggs"])
}
