import Automerge
import Foundation
import Testing

/// Regressions in Automerge core exercised through the Swift API.
@Suite("automerge regressions")
struct AutomergeRegressionTests {
    /// automerge 0.7.2 panicked in its change collector, and since `generateSyncMessage` doesn't throw,
    /// syncing crashed the app.
    @Test("Encoding a change that increments a counter in a list and then inserts into the list")
    func incrementedListCounterEncodes() throws {
        let doc = Document()
        try doc.change { edit in
            let list = try edit.makeList("list", [.counter(1)])
            try edit.increment(at: 0, in: list)
            try edit.insert(.null, at: 1, in: list)
        }

        // Both of these rebuild the change's bytes; the second is what syncing does.
        let history = try doc.snapshot.changes().map(\.hash)
        #expect(history.compactMap { doc.change(with: $0) }.count == history.count)
        #expect(doc.syncMessage(for: SyncState()) != nil)
    }

    // automerge/automerge#1847: removing the middle candidate must not shift later list indexes.
    @Test("Deleting after a conflicted counter increment removes the intended element", arguments: [true, false])
    func deleteAfterConflictedIncrement(sameTransaction: Bool) throws {
        let doc = Document()
        try doc.setActor(actor(0))
        let list = try doc.change { try $0.makeList("list", ["a", "b", "c", "d"]) }.result
        let base = doc.snapshot
        let writes: [AutomergeValue] = [.counter(2), "plain", .counter(9)]
        for (index, value) in writes.enumerated() {
            let peer = base.fork()
            try peer.setActor(actor(UInt8(index + 1)))
            try peer.change { try $0.set(at: 0, to: value, in: list) }
            try doc.merge(peer.snapshot)
        }
        #expect(try doc.snapshot.candidates(at: 0, in: list).count == 3)

        try doc.change { edit in
            try edit.increment(at: 0, in: list)
            if sameTransaction { try edit.remove(at: 2, from: list) }
        }
        if !sameTransaction {
            #expect(try doc.snapshot.count(of: list) == 4)
            try doc.change { try $0.remove(at: 2, from: list) }
        }

        let reopened = try Document(doc.snapshot.save())
        for snapshot in [doc.snapshot, reopened.snapshot] {
            #expect(try snapshot.count(of: list) == 3)
            let values = try snapshot.values(in: list)
            let candidates = try snapshot.candidates(at: 0, in: list).map(\.value)
            #expect(values == [.scalar(.counter(10)), .scalar(.string("b")), .scalar(.string("d"))])
            #expect(Set(candidates) == [.scalar(.counter(3)), .scalar(.counter(10))])
        }
    }

    @Test("Merge order doesn't change a key's conflicting values")
    func mergeOrderDoesNotChangeConflicts() throws {
        let base = Document()
        try base.setActor(actor(0))
        try base.change { try $0.set("a", to: .null) }
        let (r0, r1, r2) = (base.snapshot.fork(), base.snapshot.fork(), base.snapshot.fork())
        try r0.setActor(actor(1))
        try r1.setActor(actor(2))
        try r2.setActor(actor(3))

        try r0.change { try $0.set("a", to: .uint(7)) }
        try r2.change { try $0.set("a", to: .counter(0)) }
        try r0.merge(r2.snapshot)
        try r1.change { try $0.remove("a") }
        try r0.change { try $0.increment("a", by: 1) }

        let forward = r0.snapshot.fork()
        try forward.merge(r1.snapshot)
        try forward.merge(r2.snapshot)
        let backward = r2.snapshot.fork()
        try backward.merge(r1.snapshot)
        try backward.merge(r0.snapshot)
        let reloaded = try Document(backward.snapshot.save())

        // automerge 0.7.2 kept the overwritten Uint(7) in memory after merging backward.
        let backwardValues = try Set(backward.snapshot.candidates("a").map(\.value))
        let forwardValues = try Set(forward.snapshot.candidates("a").map(\.value))
        let reloadedValues = try Set(reloaded.snapshot.candidates("a").map(\.value))
        #expect(forwardValues == [.scalar(.counter(1))])
        #expect(backwardValues == forwardValues)
        #expect(reloadedValues == forwardValues)
    }

    @Test("Merge order doesn't change a key's visible value")
    func mergeOrderDoesNotChangeWinner() throws {
        let base = Document()
        try base.setActor(actor(0))
        try base.change { try $0.set("x", to: .int(0)) }
        let (r0, r1, r2) = (base.snapshot.fork(), base.snapshot.fork(), base.snapshot.fork())
        try r0.setActor(actor(1))
        try r1.setActor(actor(2))
        try r2.setActor(actor(3))

        try r1.change { try $0.set("d", to: .counter(0)) }
        try r0.change { try $0.set("d", to: .counter(7)) }
        _ = try r0.change { try $0.makeMap("d") }.result
        try r2.change { try $0.set("d", to: .counter(0)) }
        try r0.merge(r2.snapshot)
        try r2.change { try $0.remove("d") }
        try r1.merge(r0.snapshot)
        try r1.change { try $0.increment("d", by: 3) }

        let forward = r0.snapshot.fork()
        try forward.merge(r1.snapshot)
        try forward.merge(r2.snapshot)
        let backward = r2.snapshot.fork()
        try backward.merge(r1.snapshot)
        try backward.merge(r0.snapshot)

        let forwardValue = try forward.snapshot["d"]
        let reloadedValue = try Document(backward.snapshot.save()).snapshot["d"]
        let backwardValue = try backward.snapshot["d"]
        // automerge 0.7.2 returned the overwritten map after merging backward, until reloaded.
        #expect(forwardValue == .scalar(.counter(3)))
        #expect(backwardValue == forwardValue)
        #expect(reloadedValue == forwardValue)
    }

    @Test("Merging into a document that made an edit that changes nothing")
    func mergeAfterEmptyEdit() throws {
        let base = Document()
        try base.setActor(actor(0))
        let (list, text) = try base.change { try ($0.makeList("list"), $0.makeText("text")) }.result
        let (r0, r1) = (base.snapshot.fork(), base.snapshot.fork())
        try r0.setActor(actor(1))
        try r1.setActor(actor(2))

        try r0.change { edit in
            try edit.insert("", at: 0, in: text)
            try edit.replace(0 ..< 0, with: [], in: list)
        }
        try r1.change { edit in
            try edit.insert("x", at: 0, in: text)
            try edit.insert(.null, at: 0, in: list)
        }
        // automerge 0.7.2 panicked with PatchLogMismatch, which surfaced as an internal error.
        try r0.merge(r1.snapshot)
        #expect(try r0.snapshot.count(of: text) == 1)
        #expect(try r0.snapshot.count(of: list) == 1)
    }
}

private func actor(_ byte: UInt8) -> ActorID {
    ActorID(data: Data(repeating: byte, count: 16))!
}
