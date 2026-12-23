import Automerge
import XCTest

/// Features that Automerge's Rust and JavaScript libraries also have.
final class RemainingCoreAPITests: XCTestCase {
    /// Exchanges messages until neither side has any left.
    private func sync(_ a: Document, _ aState: SyncState, _ b: Document, _ bState: SyncState) throws {
        for _ in 0 ..< 50 {
            let toB = a.generateSyncMessage(state: aState)
            if let toB { try b.receiveSyncMessage(state: bState, message: toB) }
            let toA = b.generateSyncMessage(state: bState)
            if let toA { try a.receiveSyncMessage(state: aState, message: toA) }
            if toA == nil, toB == nil { return }
        }
        XCTFail("The peers never finished")
    }

    private func textDocument(_ value: String) throws -> (Document, ObjId) {
        let doc = Document()
        let text = try doc.putObject(obj: .ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: value)
        doc.commitWith()
        return (doc, text)
    }

    // MARK: Objects that aren't in the document

    func testAnObjectFromAnotherDocumentThrowsInsteadOfCrashing() throws {
        let (_, foreign) = try textDocument("Hello")
        let doc = Document()
        XCTAssertThrowsError(try doc.objectType(obj: foreign)) { XCTAssertTrue($0 is DocError) }
        XCTAssertThrowsError(try AutomergeText(doc: doc, objId: foreign)) { XCTAssertTrue($0 is DocError) }
        XCTAssertThrowsError(try AutomergeText("x").bind(doc: doc, id: foreign)) { XCTAssertTrue($0 is DocError) }
        XCTAssertThrowsError(try doc.difference(obj: foreign, from: [], to: doc.heads()))
    }

    func testAnObjectThatWasRolledBackThrows() throws {
        let doc = Document()
        let list = try doc.putObject(obj: .ROOT, key: "list", ty: .List)
        doc.rollback()
        XCTAssertThrowsError(try doc.objectType(obj: list))
    }

    // MARK: Change hashes

    func testAChangeHashRoundTripsAsText() throws {
        let (doc, _) = try textDocument("Hello")
        let hash = try XCTUnwrap(doc.heads().first)
        XCTAssertEqual(hash.description.count, 64)
        XCTAssertEqual(ChangeHash(hash.description), hash)
        XCTAssertEqual(ChangeHash(hash.description.uppercased()), hash)

        let encoded = try JSONEncoder().encode(doc.heads())
        XCTAssertEqual(String(data: encoded, encoding: .utf8), "[\"\(hash)\"]")
        let decoded = try JSONDecoder().decode(Set<ChangeHash>.self, from: encoded)
        XCTAssertEqual(try doc.forkAt(heads: decoded).heads(), doc.heads())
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
        XCTAssertFalse(doc.hasHeads([unknown]))
        XCTAssertFalse(doc.hasHeads(doc.heads().union([unknown])))
        XCTAssertTrue(doc.hasHeads(doc.heads()))
        XCTAssertTrue(doc.hasHeads([]))
        XCTAssertNil(doc.change(hash: unknown))
        XCTAssertEqual(doc.missingDependencies(heads: [unknown]), [unknown])

        let before = doc.heads()
        XCTAssertThrowsError(try doc.change(at: [unknown]) { _ in XCTFail("There is no such version") })
        XCTAssertEqual(doc.heads(), before)
        XCTAssertEqual(try doc.text(obj: text), "Hello")
    }

    // MARK: Comparing one object

    func testDifferenceOfOneObject() throws {
        let (doc, text) = try textDocument("Hello")
        let list = try doc.putObject(obj: .ROOT, key: "list", ty: .List)
        let map = try doc.insertObject(obj: list, index: 0, ty: .Map)
        let before = doc.heads()
        try doc.spliceText(obj: text, start: 5, delete: 0, value: "!")
        try doc.insert(obj: list, index: 1, value: .Int(1))
        try doc.put(obj: map, key: "inside", value: .Int(2))
        let after = doc.heads()

        let ofText = try doc.difference(obj: text, from: before, to: after)
        XCTAssertEqual(ofText.map(\.action), [.SpliceText(obj: text, index: 5, value: "!", marks: [:])])
        XCTAssertEqual(ofText.first?.path, [PathElement(obj: .ROOT, prop: .Key("text"))])

        func objects(recursive: Bool) throws -> Int {
            try doc.difference(obj: list, from: before, to: after, recursive: recursive).count
        }
        XCTAssertEqual(try objects(recursive: true), 2)
        XCTAssertEqual(try objects(recursive: false), 1)
        XCTAssertEqual(doc.difference(from: before, to: after).count, 3)
        XCTAssertEqual(try doc.difference(obj: text, from: after, to: after), [])
    }

    // MARK: Editing an earlier version

    func testAChangeToAnEarlierVersionMergesWithLaterOnes() throws {
        let (doc, text) = try textDocument("Hello world")
        let shown = doc.heads()
        try doc.spliceText(obj: text, start: 0, delete: 0, value: "Oh. ")
        doc.commitWith()

        var seen = ""
        let edited = try doc.change(at: shown, message: "Punctuated", timestamp: Date(timeIntervalSince1970: 5)) {
            seen = try $0.text(obj: text)
            try $0.spliceText(obj: text, start: 5, delete: 0, value: ",")
        }
        XCTAssertEqual(seen, "Hello world")
        XCTAssertEqual(try doc.text(obj: text), "Oh. Hello, world")
        XCTAssertEqual(try doc.textAt(obj: text, heads: edited), "Hello, world")
        XCTAssertEqual(doc.heads().count, 2)
        let change = try XCTUnwrap(edited.first.flatMap { doc.changeMetadata(hash: $0) })
        XCTAssertEqual(change.message, "Punctuated")
        XCTAssertEqual(Set(change.deps), shown)
        XCTAssertEqual(try Document(doc.save()).text(obj: text), "Oh. Hello, world")
    }

    /// The core's own way to edit an earlier version misplaces these edits (automerge/automerge#1802).
    func testUpdateSpansOnAnEarlierVersion() throws {
        let (doc, text) = try textDocument("Hello world")
        let shown = doc.heads()
        try doc.spliceText(obj: text, start: 11, delete: 0, value: " and more typed later")
        doc.commitWith()
        try doc.change(at: shown) {
            try $0.updateSpans(obj: text, spans: [.text("Hello there world", marks: [:])])
        }
        XCTAssertEqual(try doc.text(obj: text), "Hello there world and more typed later")
    }

    func testAFailedChangeToAnEarlierVersionLeavesTheDocumentAlone() throws {
        struct Stop: Error {}
        let (doc, text) = try textDocument("Hello")
        let shown = doc.heads()
        XCTAssertThrowsError(try doc.change(at: shown) {
            try $0.spliceText(obj: text, start: 0, delete: 5, value: "Bye")
            $0.commitWith()
            throw Stop()
        }) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(doc.heads(), shown)
        XCTAssertEqual(try doc.text(obj: text), "Hello")
    }

    func testAChangeToAnEarlierVersionWithNoEdits() throws {
        let (doc, _) = try textDocument("Hello")
        let shown = doc.heads()
        try doc.put(obj: .ROOT, key: "later", value: .Int(1))
        let now = doc.heads()
        XCTAssertEqual(try doc.change(at: shown) { _ in }, shown)
        XCTAssertEqual(doc.heads(), now)
    }

    func testAChangeToAnEarlierVersionKeepsTheAuthorAndEncoding() throws {
        let author = AuthorId(uuid: UUID())
        let doc = Document(textEncoding: .utf16, author: author)
        let text = try doc.putObject(obj: .ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: "🌊!")
        let edited = try doc.change(at: doc.heads()) {
            try $0.spliceText(obj: text, start: 2, delete: 1, value: "?")
        }
        XCTAssertEqual(try doc.text(obj: text), "🌊?")
        let change = try XCTUnwrap(edited.first.flatMap { doc.change(hash: $0) })
        XCTAssertEqual(doc.author(of: change), author)
    }

    // MARK: Empty changes and statistics

    func testAnEmptyChangeJoinsTheHeads() throws {
        let (doc, text) = try textDocument("Hello")
        let peer = doc.fork()
        try peer.put(obj: .ROOT, key: "peer", value: .Int(1))
        try doc.put(obj: .ROOT, key: "local", value: .Int(2))
        try doc.merge(other: peer)
        let merged = doc.heads()
        XCTAssertEqual(merged.count, 2)

        let hash = doc.emptyChange(message: "Reviewed", timestamp: Date(timeIntervalSince1970: 7))
        XCTAssertEqual(doc.heads(), [hash])
        let change = try XCTUnwrap(doc.changeMetadata(hash: hash))
        XCTAssertEqual(Set(change.deps), merged)
        XCTAssertEqual(change.message, "Reviewed")
        XCTAssertEqual(change.timestamp, Date(timeIntervalSince1970: 7))
        XCTAssertEqual(try Document(doc.save()).heads(), [hash])
        XCTAssertEqual(try doc.text(obj: text), "Hello")
    }

    func testAnEmptyChangeKeepsOpenEdits() throws {
        let doc = Document()
        try doc.put(obj: .ROOT, key: "a", value: .Int(1))
        doc.emptyChange()
        XCTAssertEqual(doc.getHistory().count, 2)
        XCTAssertEqual(doc.rollback(), 0)
        XCTAssertEqual(try doc.get(obj: .ROOT, key: "a"), .Scalar(.Int(1)))
    }

    func testStatistics() throws {
        let doc = Document()
        XCTAssertEqual(doc.statistics().changes, 0)
        XCTAssertEqual(doc.statistics().operations, 0)
        try doc.put(obj: .ROOT, key: "a", value: .Int(1))
        try doc.put(obj: .ROOT, key: "a", value: .Int(2))
        doc.commitWith()
        let peer = doc.fork()
        try peer.put(obj: .ROOT, key: "b", value: .Int(1))
        try doc.merge(other: peer)
        let statistics = doc.statistics()
        XCTAssertEqual(statistics.changes, 2)
        XCTAssertEqual(statistics.operations, 3)
        XCTAssertEqual(statistics.actors, 2)
    }

    // MARK: Sync

    func testPeerHasAllChanges() throws {
        let (doc, _) = try textDocument("Hello")
        let peer = Document()
        let (state, peerState) = (SyncState(), SyncState())
        XCTAssertFalse(doc.peerHasAllChanges(state: state))
        try sync(doc, state, peer, peerState)
        XCTAssertTrue(doc.peerHasAllChanges(state: state))
        XCTAssertTrue(peer.peerHasAllChanges(state: peerState))

        try doc.put(obj: .ROOT, key: "more", value: .Int(1))
        XCTAssertFalse(doc.peerHasAllChanges(state: state))
        let message = try XCTUnwrap(doc.generateSyncMessage(state: state))
        try peer.receiveSyncMessage(state: peerState, message: message)
        XCTAssertFalse(doc.peerHasAllChanges(state: state), "The peer hasn't confirmed it")
        try sync(doc, state, peer, peerState)
        XCTAssertTrue(doc.peerHasAllChanges(state: state))
    }

    func testAReadOnlySideSendsButIgnoresChanges() throws {
        let publisher = Document()
        try publisher.put(obj: .ROOT, key: "published", value: .Int(1))
        let reader = Document()
        try reader.put(obj: .ROOT, key: "own", value: .Int(2))
        let (state, readerState) = (SyncState(readOnly: true), SyncState())
        XCTAssertTrue(state.isReadOnly)
        XCTAssertFalse(readerState.isReadOnly)

        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(publisher.keys(obj: .ROOT), ["published"])
        XCTAssertEqual(reader.keys(obj: .ROOT), ["own", "published"])
        XCTAssertTrue(readerState.isPeerReadOnly)
        XCTAssertFalse(state.isPeerReadOnly)

        state.isReadOnly = false
        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(publisher.heads(), reader.heads())
        XCTAssertFalse(readerState.isPeerReadOnly)
    }

    func testResettingKeepsAReadOnlyStateReadOnly() throws {
        let publisher = Document()
        let reader = Document()
        try reader.put(obj: .ROOT, key: "own", value: .Int(2))
        let (state, readerState) = (SyncState(readOnly: true), SyncState())
        try sync(publisher, state, reader, readerState)
        state.reset()
        readerState.reset()
        XCTAssertTrue(state.isReadOnly)
        try sync(publisher, state, reader, readerState)
        XCTAssertEqual(publisher.keys(obj: .ROOT), [])
        XCTAssertFalse(try SyncState(bytes: state.encode()).isReadOnly, "The encoding leaves it out")
    }

    // MARK: Loading incomplete data

    func testLoadingAFileWithADamagedEnd() throws {
        let (doc, text) = try textDocument("Hello")
        let saved = doc.save()
        try doc.spliceText(obj: text, start: 5, delete: 0, value: "!")
        let newer = doc.encodeNewChanges()
        for damaged in [saved + newer.dropLast(3), saved + Data([1, 2, 3])] {
            XCTAssertThrowsError(try Document(damaged)) { XCTAssertTrue($0 is LoadError) }
            XCTAssertThrowsError(try Document(damaged, allowMissingChanges: false))
            let loaded = try Document(damaged, allowMissingChanges: true)
            XCTAssertEqual(try loaded.text(obj: text), "Hello")
            XCTAssertEqual(try Document(loaded.save()).text(obj: text), "Hello")
        }
        XCTAssertEqual(try Document(saved + newer, allowMissingChanges: true).text(obj: text), "Hello!")
        XCTAssertThrowsError(try Document(Data([1, 2, 3]), allowMissingChanges: true))
        XCTAssertThrowsError(try Document(saved.dropLast(3), allowMissingChanges: true))
    }

    func testLoadingChangesWithoutTheirDependencies() throws {
        let (doc, text) = try textDocument("Hello")
        let first = doc.heads()
        let start = doc.save()
        try doc.spliceText(obj: text, start: 5, delete: 0, value: "!")
        let later = try doc.encodeChangesSince(heads: first)
        XCTAssertThrowsError(try Document(later))
        let loaded = try Document(later, allowMissingChanges: true)
        XCTAssertEqual(loaded.heads(), [])
        XCTAssertEqual(loaded.missingDependencies(), first)
        try loaded.applyEncodedChanges(encoded: start)
        XCTAssertEqual(try loaded.text(obj: text), "Hello!")
    }
}
