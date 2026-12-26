@testable import Automerge
import XCTest

extension Data {
    func hexEncodedString() -> String {
        map { String(format: "%02hhx", $0) }.joined()
    }
}

class PatchesTestCase: XCTestCase {
    func testMergeReturningPatches() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value1")) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.set("key2", to: .string("value2")) }

        let patches = try! doc.merge(doc2.snapshot).patches()

        XCTAssertEqual(
            patches.map(\.action),
            [.set(.key("key2"), .scalar(.string("value2")))]
        )
        XCTAssertEqual(patches.map(\.object), [AnyObjectID(MapID.root)])
        XCTAssertEqual(patches.map(\.path), [[]])
    }

    func testReceiveSyncMessageWithPatches() throws {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value1")) }

        // create a second, identical, document
        let doc2 = doc.snapshot.fork()

        // get in sync so that the next message we generate is the one which contains the next change
        let state1 = SyncState()
        let state2 = SyncState()

        sync(doc, state1, doc2, state2)
        let doc1_serialized = doc.snapshot.save()
        let doc2_serialized = doc2.snapshot.save()
        XCTAssertEqual(doc1_serialized, doc2_serialized)

        let msg_before_update = doc2.syncMessage(for: state2)

        try! doc2.change { try $0.set("key2", to: .string("value2")) }
        // now generate the message
        let optional_msg = doc2.syncMessage(for: state2)
        XCTAssertNotEqual(msg_before_update, optional_msg)

        // A non-nil message indicates that there are changes pending.
        var nextMessage = try XCTUnwrap(optional_msg)

        // The bloom filter used by sync is probabilistic, so the change may not arrive in the first
        // message. Keep exchanging messages until the documents are in sync, collecting every patch doc
        // receives along the way; across the whole exchange there must be exactly the one change.
        var patches: [Patch] = []
        for _ in 0 ..< 100 {
            patches += try doc.receiveSyncMessage(nextMessage, from: state1).patches()
            guard let reply = doc.syncMessage(for: state1) else { break }
            try doc2.receiveSyncMessage(reply, from: state2)
            guard let message = doc2.syncMessage(for: state2) else { break }
            nextMessage = message
        }

        XCTAssertEqual(
            patches.map(\.action),
            [.set(.key("key2"), .scalar(.string("value2")))]
        )
        XCTAssertEqual(patches.map(\.object), [AnyObjectID(MapID.root)])
        XCTAssertEqual(patches.map(\.path), [[]])
        XCTAssertEqual(doc.heads, doc2.heads)
    }

    func testApplyEncodedChangesWithPatches() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value1")) }

        let doc2 = doc.snapshot.fork()
        let heads = doc2.heads

        try! doc2.change { try $0.set("key2", to: .string("value2")) }
        let encoded = try! doc2.snapshot.encodedChanges(since: heads)

        let patches = try! doc.apply(encoded).patches()

        XCTAssertEqual(
            patches.map(\.action),
            [.set(.key("key2"), .scalar(.string("value2")))]
        )
        XCTAssertEqual(patches.map(\.object), [AnyObjectID(MapID.root)])
        XCTAssertEqual(patches.map(\.path), [[]])
    }

    /// Edits one list item in two documents, and returns the one that has both edits. `version` is what a reader had
    /// before them. The last value wins.
    private func conflictedList(
        losing: AutomergeValue, winning: AutomergeValue
    ) throws -> (list: ListID, version: Snapshot, both: Document) {
        let doc = Document()
        let list = try doc.change { try $0.makeList("list", ["first"]) }.result
        let other = doc.snapshot.fork()
        try other.change { try $0.set(at: 0, to: losing, in: list) }
        try doc.change { try $0.set(at: 0, to: "early", in: list) }
        let version = doc.snapshot
        try doc.change { try $0.set(at: 0, to: winning, in: list) }
        try doc.merge(other.snapshot)
        return (list, version, doc)
    }

    func testPatchesGiveTheListValueThatWins() throws {
        let (list, version, both) = try conflictedList(losing: "loses", winning: "wins")
        let expected: [Patch.Action] = [.set(.index(0), .scalar("wins")), .conflict(.index(0))]

        XCTAssertEqual(try version.fork().merge(both.snapshot).patches().map(\.action), expected)
        let changes = try both.snapshot.encodedChanges(since: version.heads)
        XCTAssertEqual(try version.fork().apply(changes).patches().map(\.action), expected)
        XCTAssertEqual(try both.snapshot.patches(from: version.heads).map(\.action), expected)
        XCTAssertEqual(
            try both.snapshot.patches(from: version.heads, in: list, recursive: false).map(\.action), expected
        )
    }

    func testPatchesGiveTheContentsOfTheListValueThatWins() throws {
        let (list, version, both) = try conflictedList(losing: ["name": "loses"], winning: ["name": "wins"])
        let patches = try version.fork().merge(both.snapshot).patches()
        guard case let .map(winner)? = try both.snapshot[0, in: list] else {
            return XCTFail("The winning value is a map")
        }

        XCTAssertEqual(patches.map(\.object), [AnyObjectID(list), AnyObjectID(list), AnyObjectID(winner)])
        XCTAssertEqual(patches.map(\.action), [
            .set(.index(0), .map(winner)), .conflict(.index(0)), .set(.key("name"), .scalar("wins")),
        ])
        XCTAssertEqual(patches.last?.path.count, 2)

        // Without nested objects, only the list's own patches.
        XCTAssertEqual(
            try both.snapshot.patches(from: version.heads, in: list, recursive: false).map(\.action),
            [.set(.index(0), .map(winner)), .conflict(.index(0))]
        )
    }
}
