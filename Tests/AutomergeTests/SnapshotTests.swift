import Automerge
import Foundation
import Testing

@Suite struct SnapshotTests {
    let document = Document()

    @Test func aSnapshotNeverChanges() throws {
        let body = try document.change { try $0.makeText("body", "one") }.result
        let old = document.snapshot
        try document.change { try $0.update(body, to: "two"); try $0.set("new", to: 1) }
        #expect(try old.string(of: body) == "one")
        #expect(try old["new"] == nil)
        #expect(try old.keys() == ["body"])
        #expect(try old.contents() == ["body": .text("one")])
        #expect(try old.changes().count == 1)
        #expect(try Document(old.save()).heads == old.heads)
        #expect(try document.snapshot(at: old.heads).string(of: body) == "one")
    }

    /// A key that an earlier version lacks mustn't read as its current value.
    @Test func missingValuesInAnEarlierVersionAreNil() throws {
        let (body, list) = try document.change { (try $0.makeText("body"), try $0.makeList("list")) }.result
        let old = document.snapshot
        try document.change { edit in
            try edit.set("key", to: 1)
            try edit.append(1, to: list)
            try edit.insertBlock(at: 0, in: body)
        }
        let id = try #require(document.snapshot.elementIDs(0 ..< 1, in: list).first)
        #expect(try old["key"] == nil)
        #expect(try old[0, in: list] == nil)
        #expect(try old[0, in: body] == nil)
        #expect(try old.position(of: id, in: list) == nil)
        #expect(try document.snapshot.position(of: id, in: list) == 0)
    }

    @Test func aVersionTheDocumentLacksThrows() throws {
        try document.change { try $0.set("a", to: 1) }
        let other = Document()
        try other.change { try $0.set("a", to: 2) }
        let snapshot = document.snapshot
        #expect(throws: AutomergeError.unknownHeads) { try document.snapshot(at: other.heads) }
        #expect(throws: AutomergeError.unknownHeads) { try snapshot.patches(from: other.heads) }
        #expect(throws: AutomergeError.unknownHeads) { try snapshot.changes(since: other.heads) }
        #expect(throws: AutomergeError.unknownHeads) { try snapshot.encodedChanges(since: other.heads) }
        #expect(!snapshot.contains(other.heads))
    }

    @Test func aSnapshotDoesNotContainLaterVersions() throws {
        try document.change { try $0.set("a", to: 1) }
        let old = document.snapshot
        try document.change { try $0.set("a", to: 2) }
        #expect(!old.contains(document.heads))
        #expect(document.snapshot.contains(old.heads))
        #expect(old.contains(.empty))
        #expect(throws: AutomergeError.unknownHeads) { try old.snapshot(at: document.heads) }
    }

    @Test func objectsFromAnotherDocumentThrow() throws {
        let other = Document()
        let text = try other.change { try $0.makeText("t", "x") }.result
        #expect(throws: AutomergeError.unknownObject) { try document.snapshot.string(of: text) }
        #expect(throws: AutomergeError.unknownObject) { try document.snapshot.count(of: text) }
        #expect(throws: AutomergeError.unknownObject) { try document.change { try $0.replace(0 ..< 0, with: "y", in: text) } }
    }

    @Test func mergingAnEarlierVersionTakesOnlyItsChanges() throws {
        try document.change { try $0.set("a", to: 1) }
        let old = document.snapshot
        try document.change { try $0.set("b", to: 2) }
        let copy = Document()
        try copy.change { try $0.set("own", to: 0) }
        let change = try copy.merge(old)
        #expect(change.origin == .remote)
        #expect(try copy.snapshot.contents() == ["a": 1, "own": 0])
        try copy.merge(document.snapshot)
        #expect(try copy.snapshot.contents() == ["a": 1, "b": 2, "own": 0])
        #expect(try document.merge(document.snapshot).isEmpty)
        #expect(try document.merge(old).isEmpty)
    }

    @Test func conflictsKeepEveryValue() throws {
        try document.change { try $0.set("k", to: 0) }
        let copy = document.snapshot.fork()
        try document.change { try $0.set("k", to: 1) }
        try copy.change { try $0.set("k", to: 2) }
        try document.merge(copy.snapshot)
        try copy.merge(document.snapshot)
        #expect(document.heads == copy.heads)
        let candidates = try document.snapshot.candidates("k")
        #expect(Set(candidates.map(\.value)) == [.scalar(.int(1)), .scalar(.int(2))])
        #expect(try candidates.last?.value == document.snapshot["k"])
        #expect(try copy.snapshot["k"] == document.snapshot["k"])
    }

    @Test func positionsFollowTheirElements() throws {
        let body = try document.change { try $0.makeText("body", "world") }.result
        let snapshot = document.snapshot
        let cursor = try snapshot.cursor(at: 2, in: body)
        let id = try #require(snapshot.elementIDs(2 ..< 3, in: body).first)
        try document.change { try $0.replace(0 ..< 0, with: "hello ", in: body) }
        #expect(try document.snapshot.position(of: cursor, in: body) == 8)
        #expect(try document.snapshot.position(of: id, in: body) == 8)
        #expect(try snapshot.position(of: cursor, in: body) == 2)
        #expect(Cursor(cursor.description) == cursor)
    }

    @Test func headsRoundTrip() throws {
        try document.change { try $0.set("a", to: 1) }
        let copy = document.snapshot.fork()
        try document.change { try $0.set("a", to: 2) }
        try copy.change { try $0.set("a", to: 3) }
        try document.merge(copy.snapshot)
        let heads = document.heads
        #expect(heads.hashes.count == 2)
        #expect(Heads(data: heads.data) == heads)
        #expect(Heads(data: Data([1])) == nil)
        #expect(try JSONDecoder().decode(Heads.self, from: JSONEncoder().encode(heads)) == heads)
    }

    @Test func damagedDataThrows() {
        for body in [Data([1, 2, 3]), Data(repeating: 0x85, count: 64)] {
            #expect { try Document(body) } throws: {
                if case AutomergeError.invalidDocument = $0 { true } else { false }
            }
            #expect { try document.receiveSyncMessage(body, from: SyncState()) } throws: {
                if case AutomergeError.invalidSyncMessage = $0 { true } else { false }
            }
        }
        #expect(document.heads.isEmpty)
    }

    @Test func syncing() throws {
        let other = Document()
        try document.change { try $0.set("a", to: 1) }
        try other.change { try $0.set("b", to: 2) }
        let (here, there) = (SyncState(), SyncState())
        for _ in 0 ..< 10 {
            if let message = document.syncMessage(for: here) { try other.receiveSyncMessage(message, from: there) }
            if let message = other.syncMessage(for: there) { try document.receiveSyncMessage(message, from: here) }
        }
        #expect(document.heads == other.heads)
        #expect(document.isSynced(with: here))
        #expect(try other.snapshot.contents() == ["a": 1, "b": 2])
    }

    @Test func eachChangeIsObservedOnce() async throws {
        var stream: AsyncStream<DocumentChange>?
        do {
            let watched = Document()
            stream = watched.changes()
            try watched.change { try $0.set("a", to: 1) }
            watched.change { _ in }
            _ = try? watched.change { try $0.set("a", to: 9); throw Stop() }
            try document.change { try $0.set("b", to: 2) }
            try watched.merge(document.snapshot)
        }
        var seen: [DocumentChange] = []
        for await change in try #require(stream) { seen.append(change) }
        #expect(seen.map(\.origin) == [.local, .remote])
        #expect(seen.first?.after == seen.last?.before)
        #expect(seen.last?.patches().map(\.action) == [.set(.key("b"), .scalar(.int(2)))])
    }

    // MARK: Threads

    @Test func snapshotsReadWhileTheDocumentIsEdited() async throws {
        let body = try document.change { try $0.makeText("body", "start") }.result
        let old = document.snapshot
        let readers = (0 ..< 4).map { _ in
            Task.detached {
                for _ in 0 ..< 200 {
                    guard try old.string(of: body) == "start",
                          try old.fork().snapshot.string(of: body) == "start",
                          try old.changes().count == 1 else { return false }
                }
                return true
            }
        }
        for _ in 0 ..< 100 {
            var typing = document.begin()
            for _ in 0 ..< 5 { try typing.replace(0 ..< 0, with: "x", in: body) }
            typing.commit()
        }
        for reader in readers { #expect(try await reader.value) }
        #expect(try document.snapshot.changes().count == 101)
        #expect(try document.snapshot.count(of: body) == 505)
    }

    @Test(.timeLimit(.minutes(1))) func twoThreadsCanMergeAPairInOppositeDirections() async throws {
        // Each document stays on one thread. The snapshots share their storage with the other thread.
        nonisolated(unsafe) let (left, right) = (Document(), Document())
        try left.change { try $0.set("a", to: 1) }
        try right.change { try $0.set("b", to: 2) }
        let (one, two) = (left.snapshot, right.snapshot)
        // Every merge takes both locks, even when it brings nothing new.
        async let first = Task.detached { for _ in 0 ..< 2000 { try left.merge(two) }; return left.heads }.value
        async let second = Task.detached { for _ in 0 ..< 2000 { try right.merge(one) }; return right.heads }.value
        let heads = try await (first, second)
        #expect(heads.0 == heads.1)
    }

    @Test func aSnapshotContainsOnlyItsOwnHistory() throws {
        let doc = try Document()
        try doc.change { try $0.set("n", to: 1) }
        let first = doc.snapshot
        try doc.change { try $0.set("n", to: 2) }
        let second = doc.snapshot
        let peer = try first.fork()
        try peer.change { try $0.set("n", to: 3) }
        let branch = peer.snapshot

        #expect(second.contains(first.heads))
        #expect(second.contains(.empty))
        #expect(!first.contains(second.heads))
        #expect(!second.contains(branch.heads))
        #expect(try second.snapshot(at: first.heads)["n"] == .scalar(.int(1)))
        #expect(throws: AutomergeError.unknownHeads) { try first.snapshot(at: second.heads) }

        // Neither side of the merge covers the other, though the document now has both.
        try doc.merge(branch)
        #expect(doc.snapshot.contains(second.heads) && doc.snapshot.contains(branch.heads))
        #expect(!second.contains(branch.heads))
        #expect(!second.contains(doc.heads))
        #expect(!first.contains(branch.heads))
    }
}
