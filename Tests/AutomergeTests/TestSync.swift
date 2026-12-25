import Automerge
import XCTest

class SyncTests: XCTestCase {
    func testSyncTwoDocs() {
        let doc1 = Document()
        trackForMemoryLeak(instance: doc1)
        let syncState1 = SyncState()

        let doc2 = Document()
        trackForMemoryLeak(instance: doc2)
        let syncState2 = SyncState()

        try! doc1.change { try $0.set("key1", to: .string("value1")) }
        try! doc2.change { try $0.set("key2", to: .string("value2")) }

        sync(doc1, syncState1, doc2, syncState2)

        for doc in [doc1, doc2] {
            XCTAssertEqual(try! doc.snapshot["key1"]!, .scalar(.string("value1")))
            XCTAssertEqual(try! doc.snapshot["key2"]!, .scalar(.string("value2")))
        }

        XCTAssertNotNil(syncState1.theirHeads)
    }

    func testEncodedSyncStateResumesSync() throws {
        let doc1 = Document()
        let doc2 = Document()
        let syncState1 = SyncState()
        try doc1.change { try $0.set("key1", to: .string("value1")) }
        sync(doc1, syncState1, doc2, SyncState())

        // Persist doc1's side of the connection, then reconnect with the restored state.
        let restored = try SyncState(bytes: syncState1.encode())
        try doc2.change { try $0.set("key2", to: .string("value2")) }
        sync(doc1, restored, doc2, SyncState())

        XCTAssertEqual(doc1.heads, doc2.heads)
        XCTAssertEqual(try doc1.snapshot["key2"], .scalar(.string("value2")))
    }

    func testSyncStateFromInvalidBytesThrows() {
        for bytes in [Data(), Data([1, 2, 3, 4]), Data(repeating: 0xFF, count: 64)] {
            XCTAssertThrowsError(try SyncState(bytes: bytes), "bytes: \(Array(bytes))") { error in
                XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
            }
        }
    }

    func testReceivingInvalidSyncMessageThrowsAndLeavesDocumentUnchanged() throws {
        let sender = Document()
        try sender.change { try $0.set("key", to: .string("value")) }
        let validMessage = try XCTUnwrap(sender.syncMessage(for: SyncState()))

        let doc = Document()
        try doc.change { try $0.set("existing", to: .int(1)) }
        let headsBefore = doc.heads

        let invalidMessages = [
            Data(),
            Data([0x42, 1, 2, 3]),
            validMessage.prefix(validMessage.count / 2),
        ]
        for message in invalidMessages {
            XCTAssertThrowsError(
                try doc.receiveSyncMessage(message, from: SyncState()),
                "message: \(Array(message))"
            ) { error in
                XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
            }
            XCTAssertThrowsError(try doc.receiveSyncMessage(message, from: SyncState()).patches()) { error in
                XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
            }
        }

        XCTAssertEqual(doc.heads, headsBefore)
        try doc.change { try $0.set("after", to: .int(2)) }
        XCTAssertEqual(try doc.snapshot.keys(), ["after", "existing"])
    }

    func testSyncConvergesAfterDroppedFirstMessageAndReset() throws {
        let doc1 = Document()
        let doc2 = Document()
        let syncState1 = SyncState()
        let syncState2 = SyncState()
        try doc1.change { try $0.set("key1", to: .int(1)) }
        try doc2.change { try $0.set("key2", to: .int(2)) }

        // Generate a message and lose it, as if the connection dropped mid-sync.
        XCTAssertNotNil(doc1.syncMessage(for: syncState1))
        syncState1.reset()
        syncState2.reset()

        sync(doc1, syncState1, doc2, syncState2)

        XCTAssertEqual(doc1.heads, doc2.heads)
        XCTAssertEqual(try doc1.snapshot.keys(), ["key1", "key2"])
        XCTAssertEqual(try doc2.snapshot.keys(), ["key1", "key2"])
    }

    /// Whether delivering `message` to `receiver` would change its document.
    ///
    /// Checked by delivering to a fork of the receiver with a copy of its sync state, so the real receiver
    /// and its state are untouched.
    func messageCarriesChanges(_ message: Data, to receiver: Document, state: SyncState) throws -> Bool {
        let scratch = receiver.snapshot.fork()
        try scratch.receiveSyncMessage(message, from: SyncState(bytes: state.encode()))
        return scratch.heads != receiver.heads
    }

    func testDuplicatedChangeCarryingMessageAppliesOnce() throws {
        let doc1 = Document()
        try doc1.change { try $0.set("count", to: .counter(0)) }
        let list = try doc1.change { try $0.makeList("list") }.result
        let doc2 = Document()
        let syncState1 = SyncState()
        let syncState2 = SyncState()
        sync(doc1, syncState1, doc2, syncState2)

        try doc1.change { try $0.increment("count", by: 5) }
        try doc1.change { try $0.insert(.string("item"), at: 0, in: list) }

        // Deliver the message that carries the new changes twice.
        var duplicated = false
        for _ in 0 ..< 10 where !duplicated {
            if let message = doc1.syncMessage(for: syncState1) {
                let carriesChanges = try messageCarriesChanges(message, to: doc2, state: syncState2)
                try doc2.receiveSyncMessage(message, from: syncState2)
                if carriesChanges {
                    try doc2.receiveSyncMessage(message, from: syncState2)
                    duplicated = true
                }
            }
            if let reply = doc2.syncMessage(for: syncState2) {
                try doc1.receiveSyncMessage(reply, from: syncState1)
            }
        }
        XCTAssertTrue(duplicated, "no message from doc1 carried the new changes")

        sync(doc1, syncState1, doc2, syncState2)

        XCTAssertEqual(doc2.heads, doc1.heads)
        XCTAssertEqual(try doc2.snapshot["count"], .scalar(.counter(5)))
        XCTAssertEqual(try doc2.snapshot.count(of: list), 1)
    }

    func testSyncRecoversFromChangeCarryingMessageDroppedMidSession() throws {
        let doc1 = Document()
        let doc2 = Document()
        let syncState1 = SyncState()
        let syncState2 = SyncState()
        try doc1.change { try $0.set("shared", to: .int(0)) }
        sync(doc1, syncState1, doc2, syncState2)

        try doc1.change { try $0.set("fromDoc1", to: .int(1)) }
        try doc2.change { try $0.set("fromDoc2", to: .int(2)) }

        // Continue the established session, losing the first message that carries doc1's new change.
        var dropped = false
        for _ in 0 ..< 10 where !dropped {
            if let message = doc1.syncMessage(for: syncState1) {
                if try messageCarriesChanges(message, to: doc2, state: syncState2) {
                    dropped = true
                } else {
                    try doc2.receiveSyncMessage(message, from: syncState2)
                }
            }
            if !dropped, let reply = doc2.syncMessage(for: syncState2) {
                try doc1.receiveSyncMessage(reply, from: syncState1)
            }
        }
        XCTAssertTrue(dropped, "no message from doc1 carried the new change")
        XCTAssertFalse(try doc2.snapshot.keys().contains("fromDoc1"))

        syncState1.reset()
        syncState2.reset()
        sync(doc1, syncState1, doc2, syncState2)

        XCTAssertEqual(doc1.heads, doc2.heads)
        XCTAssertEqual(try doc1.snapshot.keys(), ["fromDoc1", "fromDoc2", "shared"])
        XCTAssertEqual(try doc2.snapshot.keys(), ["fromDoc1", "fromDoc2", "shared"])
    }

    func testSyncStateRemainsUsableAfterMalformedMessage() throws {
        let doc1 = Document()
        let doc2 = Document()
        let syncState1 = SyncState()
        let syncState2 = SyncState()
        try doc1.change { try $0.set("shared", to: .int(0)) }
        sync(doc1, syncState1, doc2, syncState2)

        // Malformed messages arrive on the established session. The truncated message comes from an
        // unrelated sync state, so the real session doesn't think anything is in flight.
        let validMessage = try XCTUnwrap(doc1.syncMessage(for: SyncState()))
        for message in [Data([0x42, 1, 2, 3]), validMessage.prefix(validMessage.count / 2)] {
            XCTAssertThrowsError(try doc2.receiveSyncMessage(message, from: syncState2)) { error in
                XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
            }
        }

        // The same sync states carry on with new edits from both sides.
        try doc1.change { try $0.set("fromDoc1", to: .int(1)) }
        try doc2.change { try $0.set("fromDoc2", to: .int(2)) }
        sync(doc1, syncState1, doc2, syncState2)

        XCTAssertEqual(doc1.heads, doc2.heads)
        XCTAssertEqual(try doc1.snapshot.keys(), ["fromDoc1", "fromDoc2", "shared"])
        XCTAssertEqual(try doc2.snapshot.keys(), ["fromDoc1", "fromDoc2", "shared"])
    }

    func testThreePeersConverge() throws {
        let peers = [Document(), Document(), Document()]
        for (index, peer) in peers.enumerated() {
            try peer.change { try $0.set("peer\(index)", to: .int(Int64(index))) }
        }

        // Peers 0 and 2 only ever talk to peer 1.
        let states = (0 ..< 4).map { _ in SyncState() }
        for _ in 0 ..< 3 {
            sync(peers[0], states[0], peers[1], states[1])
            sync(peers[1], states[2], peers[2], states[3])
        }

        let expectedKeys = ["peer0", "peer1", "peer2"]
        for peer in peers {
            XCTAssertEqual(try peer.snapshot.keys(), expectedKeys)
            XCTAssertEqual(peer.heads, peers[0].heads)
        }
    }

    func testSyncLargeConcurrentHistories() throws {
        let doc1 = Document()
        let doc2 = doc1.snapshot.fork()
        let list1 = try doc1.change { try $0.makeList("list1") }.result
        let list2 = try doc2.change { try $0.makeList("list2") }.result
        for i in 0 ..< 500 {
            try doc1.change { try $0.insert(.int(Int64(i)), at: i, in: list1) }
            try doc2.change { try $0.insert(.int(Int64(i)), at: i, in: list2) }
            // Commit periodically so the histories contain many separate changes.
            if i % 10 == 0 {
            }
        }

        sync(doc1, SyncState(), doc2, SyncState())

        XCTAssertEqual(doc1.heads, doc2.heads)
        XCTAssertEqual(try doc1.snapshot.count(of: list2), 500)
        XCTAssertEqual(try doc2.snapshot.count(of: list1), 500)
    }
}

/// Exchanges sync messages between two documents until neither has anything left to send.
///
/// Fails the calling test, rather than looping forever, if the documents don't settle within `maxRounds`.
func sync(
    _ doc1: Document,
    _ sync1: SyncState,
    _ doc2: Document,
    _ sync2: SyncState,
    maxRounds: Int = 100,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        for _ in 0 ..< maxRounds {
            var quiet = true

            if let msg = doc1.syncMessage(for: sync1) {
                quiet = false
                try doc2.receiveSyncMessage(msg, from: sync2)
            }

            if let msg = doc2.syncMessage(for: sync2) {
                quiet = false
                try doc1.receiveSyncMessage(msg, from: sync1)
            }

            if quiet {
                return
            }
        }
        XCTFail("documents did not finish syncing within \(maxRounds) rounds", file: file, line: line)
    } catch {
        XCTFail("sync failed: \(error)", file: file, line: line)
    }
}
