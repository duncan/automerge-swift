import Automerge
import XCTest

/// Features that Automerge's Rust and JavaScript libraries also have.
final class RemainingCoreAPITests: XCTestCase {
    /// Exchanges messages until neither side has any left.
    private func sync(_ a: Document, _ aState: SyncState, _ b: Document, _ bState: SyncState) throws {
        for _ in 0 ..< 50 {
            let toB = a.syncMessage(for: aState)
            if let toB { try b.receiveSyncMessage(toB, from: bState) }
            let toA = b.syncMessage(for: bState)
            if let toA { try a.receiveSyncMessage(toA, from: aState) }
            if toA == nil, toB == nil { return }
        }
        XCTFail("The peers never finished")
    }

    private func textDocument(_ value: String) throws -> (Document, TextID) {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert(value, at: 0, in: text) }
        return (doc, text)
    }

    // MARK: Objects that aren't in the document

    func testAnObjectFromAnotherDocumentThrowsInsteadOfCrashing() throws {
        let (_, foreign) = try textDocument("Hello")
        let doc = Document()
        XCTAssertThrowsError(try doc.snapshot.string(of: foreign)) { XCTAssertEqual($0 as? AutomergeError, .unknownObject) }
        XCTAssertThrowsError(try doc.snapshot.count(of: foreign)) { XCTAssertTrue($0 is AutomergeError) }
        XCTAssertThrowsError(try doc.change { try $0.insert("x", at: 0, in: foreign) }) {
            XCTAssertTrue($0 is AutomergeError)
        }
        XCTAssertThrowsError(try doc.snapshot.patches(from: .empty, in: foreign))
    }

    func testAnObjectThatWasRolledBackThrows() throws {
        let doc = Document()
        var transaction = doc.begin()
        let list = try transaction.makeList("list")
        _ = consume transaction
        XCTAssertThrowsError(try doc.snapshot.count(of: list))
    }

    // MARK: Change hashes

    func testAChangeHashRoundTripsAsText() throws {
        let (doc, _) = try textDocument("Hello")
        let hash = try XCTUnwrap(doc.heads.hashes.first)
        XCTAssertEqual(hash.description.count, 64)
        XCTAssertEqual(ChangeHash(hash.description), hash)
        XCTAssertEqual(ChangeHash(hash.description.uppercased()), hash)

        let encoded = try JSONEncoder().encode(doc.heads)
        XCTAssertEqual(String(data: encoded, encoding: .utf8), "[\"\(hash)\"]")
        let decoded = try JSONDecoder().decode(Heads.self, from: encoded)
        XCTAssertEqual(try doc.snapshot(at: decoded).fork().heads, doc.heads)
    }

    func testTextThatIsntAChangeHashIsRefused() {
        let zeros = String(repeating: "0", count: 64)
        XCTAssertNotNil(ChangeHash(zeros))
        for text in ["", "ab", zeros + "00", String(zeros.dropLast()), String(zeros.dropLast()) + "g",
                     String(zeros.dropLast(2)) + "+1", String(zeros.dropLast(2)) + "é", zeros + "é",
                     String(zeros.dropLast()) + "٣"]
        {
            XCTAssertNil(ChangeHash(text), text)
        }
        XCTAssertThrowsError(try JSONDecoder().decode([ChangeHash].self, from: Data("[\"ab\"]".utf8))) {
            XCTAssertTrue($0 is DecodingError)
        }
    }

    func testAWellFormedHashThatNoDocumentHas() throws {
        let (doc, text) = try textDocument("Hello")
        let unknown = try XCTUnwrap(ChangeHash(String(repeating: "0", count: 64)))
        XCTAssertFalse(doc.snapshot.contains(Heads([unknown])))
        XCTAssertFalse(doc.snapshot.contains(Heads(doc.heads.hashes.union([unknown]))))
        XCTAssertTrue(doc.snapshot.contains(doc.heads))
        XCTAssertTrue(doc.snapshot.contains(.empty))
        XCTAssertNil(doc.snapshot.change(unknown))
        XCTAssertEqual(doc.missingChanges(for: Heads([unknown])), [unknown])

        let before = doc.heads
        XCTAssertThrowsError(try doc.snapshot(at: Heads([unknown])))
        XCTAssertEqual(doc.heads, before)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello")
    }

    // MARK: Comparing one object

    func testDifferenceOfOneObject() throws {
        let (doc, text) = try textDocument("Hello")
        let list = try doc.change { try $0.makeList("list") }.result
        let map = try doc.change { try $0.insertMap(at: 0, in: list) }.result
        let before = doc.heads
        try doc.change { try $0.insert("!", at: 5, in: text) }
        try doc.change { try $0.insert(.int(1), at: 1, in: list) }
        try doc.change { try $0.set("inside", to: .int(2), in: map) }
        let after = doc.heads

        let ofText = try doc.snapshot(at: after).patches(from: before, in: text)
        XCTAssertEqual(ofText.map(\.action), [.insertText("!", at: 5, marks: [:])])
        XCTAssertEqual(ofText.first?.path.map(\.prop), [.key("text")])
        XCTAssertEqual(ofText.first?.object, AnyObjectID(text))

        func objects(recursive: Bool) throws -> Int {
            try doc.snapshot(at: after).patches(from: before, in: list, recursive: recursive).count
        }
        XCTAssertEqual(try objects(recursive: true), 2)
        XCTAssertEqual(try objects(recursive: false), 1)
        XCTAssertEqual(try doc.snapshot(at: after).patches(from: before).count, 3)
        XCTAssertEqual(try doc.snapshot(at: after).patches(from: after, in: text), [])
    }

    // MARK: Editing an earlier version

    func testAChangeToAnEarlierVersionMergesWithLaterOnes() throws {
        let (doc, text) = try textDocument("Hello world")
        let shown = doc.heads
        try doc.change { try $0.insert("Oh. ", at: 0, in: text) }

        let earlier = try doc.snapshot(at: shown).fork()
        XCTAssertEqual(try earlier.snapshot.string(of: text), "Hello world")
        let edited = try earlier.change(message: "Punctuated", at: Date(timeIntervalSince1970: 5)) {
            try $0.insert(",", at: 5, in: text)
        }.change.after
        try doc.merge(earlier.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Oh. Hello, world")
        XCTAssertEqual(try doc.snapshot(at: edited).string(of: text), "Hello, world")
        XCTAssertEqual(doc.heads.hashes.count, 2)
        let change = try XCTUnwrap(doc.snapshot.changes().first { edited.hashes == [$0.hash] })
        XCTAssertEqual(change.message, "Punctuated")
        XCTAssertEqual(Heads(change.deps), shown)
        XCTAssertEqual(try Document(doc.snapshot.save()).snapshot.string(of: text), "Oh. Hello, world")
    }

    /// The core's own way to edit an earlier version misplaces these edits (automerge/automerge#1802). A fork
    /// doesn't.
    func testUpdateSpansOnAnEarlierVersion() throws {
        let (doc, text) = try textDocument("Hello world")
        let shown = doc.heads
        try doc.change { try $0.insert(" and more typed later", at: 11, in: text) }
        let earlier = try doc.snapshot(at: shown).fork()
        try earlier.change { try $0.update(text, to: [.text("Hello there world", marks: [:])]) }
        try doc.merge(earlier.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello there world and more typed later")
    }

    func testAChangeToAnEarlierVersionKeepsTheAuthorAndEncoding() throws {
        let author = AuthorID(uuid: UUID())
        let doc = Document(textEncoding: .utf16, author: author)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("🌊!", at: 0, in: text) }
        let earlier = try doc.snapshot(at: doc.heads).fork()
        XCTAssertEqual(earlier.textEncoding, .utf16)
        let edited = try earlier.change { try $0.replace(2 ..< 3, with: "?", in: text) }.change.after
        try doc.merge(earlier.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: text), "🌊?")
        let change = try XCTUnwrap(edited.hashes.first.flatMap { doc.snapshot.change($0) })
        XCTAssertEqual(doc.snapshot.author(of: change.actorID), author)
    }

    // MARK: Empty changes and statistics

    func testAnEmptyChangeJoinsTheHeads() throws {
        let (doc, text) = try textDocument("Hello")
        let peer = doc.snapshot.fork()
        try peer.change { try $0.set("peer", to: .int(1)) }
        try doc.change { try $0.set("local", to: .int(2)) }
        try doc.merge(peer.snapshot)
        let merged = doc.heads
        XCTAssertEqual(merged.hashes.count, 2)

        let reviewed = doc.addEmptyChange(message: "Reviewed", at: Date(timeIntervalSince1970: 7)).after
        XCTAssertEqual(doc.heads, reviewed)
        let change = try XCTUnwrap(doc.snapshot.changes().last)
        XCTAssertEqual(Heads([change.hash]), reviewed)
        XCTAssertEqual(Heads(change.deps), merged)
        XCTAssertEqual(change.message, "Reviewed")
        XCTAssertEqual(change.timestamp, Date(timeIntervalSince1970: 7))
        XCTAssertEqual(try Document(doc.snapshot.save()).heads, reviewed)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello")
    }

    func testStatistics() throws {
        let doc = Document()
        XCTAssertEqual(doc.statistics.changes, 0)
        XCTAssertEqual(doc.statistics.operations, 0)
        try doc.change { edit in
            try edit.set("a", to: .int(1))
            try edit.set("a", to: .int(2))
        }
        let peer = doc.snapshot.fork()
        try peer.change { try $0.set("b", to: .int(1)) }
        try doc.merge(peer.snapshot)
        let statistics = doc.statistics
        XCTAssertEqual(statistics.changes, 2)
        XCTAssertEqual(statistics.operations, 3)
        XCTAssertEqual(statistics.actors, 2)
    }

    // MARK: Sync

    func testPeerHasAllChanges() throws {
        let (doc, _) = try textDocument("Hello")
        let peer = Document()
        let (state, peerState) = (SyncState(), SyncState())
        XCTAssertFalse(doc.isSynced(with: state))
        try sync(doc, state, peer, peerState)
        XCTAssertTrue(doc.isSynced(with: state))
        XCTAssertTrue(peer.isSynced(with: peerState))

        try doc.change { try $0.set("more", to: .int(1)) }
        XCTAssertFalse(doc.isSynced(with: state))
        let message = try XCTUnwrap(doc.syncMessage(for: state))
        try peer.receiveSyncMessage(message, from: peerState)
        XCTAssertFalse(doc.isSynced(with: state), "The peer hasn't confirmed it")
        try sync(doc, state, peer, peerState)
        XCTAssertTrue(doc.isSynced(with: state))
    }

    func testAReadOnlySideSendsButIgnoresChanges() throws {
        let publisher = Document()
        try publisher.change { try $0.set("published", to: .int(1)) }
        let reader = Document()
        try reader.change { try $0.set("own", to: .int(2)) }
        let (state, readerState) = (SyncState(readOnly: true), SyncState())
        XCTAssertTrue(state.isReadOnly)
        XCTAssertFalse(readerState.isReadOnly)

        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(try publisher.snapshot.keys(), ["published"])
        XCTAssertEqual(try reader.snapshot.keys(), ["own", "published"])
        XCTAssertTrue(readerState.isPeerReadOnly)
        XCTAssertFalse(state.isPeerReadOnly)

        state.isReadOnly = false
        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(publisher.heads, reader.heads)
        XCTAssertFalse(readerState.isPeerReadOnly)
    }

    func testResettingKeepsAReadOnlyStateReadOnly() throws {
        let publisher = Document()
        let reader = Document()
        try reader.change { try $0.set("own", to: .int(2)) }
        let (state, readerState) = (SyncState(readOnly: true), SyncState())
        try sync(publisher, state, reader, readerState)
        state.reset()
        readerState.reset()
        XCTAssertTrue(state.isReadOnly)
        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(try publisher.snapshot.keys(), [])
        XCTAssertFalse(try SyncState(bytes: state.encode()).isReadOnly, "The encoding leaves it out")
    }

    // MARK: Loading incomplete data

    func testLoadingAFileWithADamagedEnd() throws {
        let (doc, text) = try textDocument("Hello")
        let saved = doc.snapshot.save()
        let first = doc.heads
        try doc.change { try $0.insert("!", at: 5, in: text) }
        let newer = try doc.snapshot.encodedChanges(since: first)
        for damaged in [saved + newer.dropLast(3), saved + Data([1, 2, 3])] {
            XCTAssertThrowsError(try Document(damaged)) { XCTAssertTrue($0 is AutomergeError) }
            XCTAssertThrowsError(try Document(damaged, allowingMissingChanges: false))
            let loaded = try Document(damaged, allowingMissingChanges: true)
            XCTAssertEqual(try loaded.snapshot.string(of: text), "Hello")
            XCTAssertEqual(try Document(loaded.snapshot.save()).snapshot.string(of: text), "Hello")
        }
        XCTAssertEqual(try Document(saved + newer, allowingMissingChanges: true).snapshot.string(of: text), "Hello!")
        XCTAssertThrowsError(try Document(Data([1, 2, 3]), allowingMissingChanges: true))
        XCTAssertThrowsError(try Document(saved.dropLast(3), allowingMissingChanges: true))
    }

    func testLoadingChangesWithoutTheirDependencies() throws {
        let (doc, text) = try textDocument("Hello")
        let first = doc.heads
        let start = doc.snapshot.save()
        try doc.change { try $0.insert("!", at: 5, in: text) }
        let later = try doc.snapshot.encodedChanges(since: first)
        XCTAssertThrowsError(try Document(later))
        let loaded = try Document(later, allowingMissingChanges: true)
        XCTAssertEqual(loaded.heads, .empty)
        XCTAssertEqual(loaded.missingChanges(), first.hashes)
        try loaded.apply(start)
        XCTAssertEqual(try loaded.snapshot.string(of: text), "Hello!")
    }
}
