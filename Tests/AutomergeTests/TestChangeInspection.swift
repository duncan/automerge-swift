@testable import Automerge
import XCTest

class ChangeInspectionTestCase: XCTestCase {
    let alice = AuthorID(data: Data("alice".utf8))!

    /// Makes a change with a message and timestamp, and returns it.
    @discardableResult
    private func makeChange(
        _ doc: Document,
        key: String = "key",
        value: String = "value",
        message: String? = nil,
        timestamp: Date = Date(timeIntervalSince1970: 1000)
    ) throws -> Change {
        try doc.change(message: message, at: timestamp) { try $0.set(key, to: .string(value)) }
        return try XCTUnwrap(doc.snapshot.change(XCTUnwrap(doc.heads.hashes.first)))
    }

    private func metadata(_ hash: ChangeHash, in doc: Document) throws -> ChangeMetadata? {
        try doc.snapshot.changes().first { $0.hash == hash }
    }

    // MARK: Change metadata

    func testMetadataMatchesTheChange() throws {
        let doc = Document()
        let first = try makeChange(doc, value: "one", message: "first", timestamp: Date(timeIntervalSince1970: 1000))
        let second = try makeChange(doc, value: "two", message: nil, timestamp: Date(timeIntervalSince1970: 2000))

        let firstMeta = try XCTUnwrap(metadata(first.hash, in: doc))
        XCTAssertEqual(firstMeta.hash, first.hash)
        XCTAssertEqual(firstMeta.actorID, doc.actor)
        XCTAssertNil(firstMeta.author)
        XCTAssertEqual(firstMeta.sequenceNumber, 1)
        XCTAssertEqual(firstMeta.message, "first")
        XCTAssertEqual(firstMeta.timestamp, first.timestamp)
        XCTAssertEqual(firstMeta.deps, [])
        XCTAssertEqual(firstMeta.startOp, 1)
        XCTAssertEqual(firstMeta.maxOp, 1)

        let secondMeta = try XCTUnwrap(metadata(second.hash, in: doc))
        XCTAssertEqual(secondMeta.sequenceNumber, 2)
        XCTAssertNil(secondMeta.message)
        XCTAssertEqual(secondMeta.timestamp, Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(secondMeta.deps, [first.hash])
        XCTAssertEqual(secondMeta.startOp, 2)
        XCTAssertEqual(secondMeta.maxOp, 2)
    }

    func testMetadataCoversEveryOperationInAChange() throws {
        let doc = Document()
        try doc.change { edit in
            try edit.set("a", to: .int(1))
            try edit.set("b", to: .int(2))
            try edit.set("c", to: .int(3))
        }
        let meta = try XCTUnwrap(doc.snapshot.changes().first)
        XCTAssertEqual(meta.startOp, 1)
        XCTAssertEqual(meta.maxOp, 3)
    }

    func testMetadataForAnUnknownHashIsNil() throws {
        let doc = Document()
        let other = Document()
        let change = try makeChange(other)
        try XCTAssertNil(metadata(change.hash, in: doc))
    }

    func testMetadataListsChangesInHistoryOrder() throws {
        let doc = Document()
        try makeChange(doc, value: "one", message: "one")
        try makeChange(doc, value: "two", message: "two")
        try makeChange(doc, value: "three", message: "three")

        let metadata = try doc.snapshot.changes()
        XCTAssertEqual(metadata.map(\.hash), try doc.snapshot.changes().map(\.hash))
        XCTAssertEqual(metadata.map(\.message), ["one", "two", "three"])
        XCTAssertEqual(metadata.map(\.sequenceNumber), [1, 2, 3])
    }

    func testMetadataOfAnEmptyDocumentIsEmpty() throws {
        XCTAssertEqual(try Document().snapshot.changes(), [])
    }

    func testMetadataSinceHeadsLeavesOutEarlierChanges() throws {
        let doc = Document()
        try makeChange(doc, value: "one", message: "one")
        let heads = doc.heads
        try makeChange(doc, value: "two", message: "two")
        try makeChange(doc, value: "three", message: "three")

        XCTAssertEqual(try doc.snapshot.changes(since: heads).map(\.message), ["two", "three"])
        XCTAssertEqual(try doc.snapshot.changes(since: doc.heads), [])
    }

    func testMetadataIncludesChangesFromOtherPeers() throws {
        let doc = Document()
        try makeChange(doc, key: "a", message: "mine")
        let heads = doc.heads

        let peer = doc.snapshot.fork()
        try makeChange(peer, key: "b", message: "theirs")
        try doc.merge(peer.snapshot)

        let added = try doc.snapshot.changes(since: heads)
        XCTAssertEqual(added.map(\.message), ["theirs"])
        XCTAssertEqual(added.first?.actorID, peer.actor)
    }

    func testMetadataHasTheAuthorOfEveryChange() throws {
        let doc = Document(author: alice)
        let first = try makeChange(doc, value: "one")
        let second = try makeChange(doc, value: "two")

        XCTAssertEqual(first.recordedAuthor, alice)
        XCTAssertNil(second.recordedAuthor)
        XCTAssertEqual(try doc.snapshot.changes().map(\.author), [alice, alice])
        try XCTAssertEqual(metadata(second.hash, in: doc)?.author, alice)
    }

    func testMetadataSurvivesSavingAndLoading() throws {
        let doc = Document(author: alice)
        try makeChange(doc, value: "one", message: "one")
        try makeChange(doc, value: "two", message: "two")

        let loaded = try Document(doc.snapshot.save())
        XCTAssertEqual(try loaded.snapshot.changes(), try doc.snapshot.changes())
    }

    // MARK: Applying one change

    func testAChangeCanBeAppliedToAnotherDocument() throws {
        let doc = Document()
        let change = try makeChange(doc)

        let other = Document()
        try other.apply(change.bytes)
        XCTAssertEqual(other.heads, doc.heads)
    }

    // MARK: Missing dependencies

    func testACompleteDocumentHasNoMissingDependencies() throws {
        let doc = Document()
        XCTAssertEqual(doc.missingChanges(), [])
        try makeChange(doc)
        XCTAssertEqual(doc.missingChanges(), [])
        XCTAssertEqual(doc.missingChanges(for: doc.heads), [])
    }

    func testAChangeReceivedBeforeItsDependencyIsMissingIt() throws {
        let doc = Document()
        let first = try makeChange(doc, value: "one")
        let second = try makeChange(doc, value: "two")

        let other = Document()
        try other.apply(second.bytes)
        XCTAssertEqual(other.heads, Heads([]), "The change waits for the one it depends upon")
        XCTAssertEqual(other.missingChanges(), [first.hash])

        try other.apply(first.bytes)
        XCTAssertEqual(other.missingChanges(), [])
        XCTAssertEqual(other.heads, doc.heads)
    }

    func testHeadsTheDocumentDoesntHaveAreMissing() throws {
        let doc = Document()
        try makeChange(doc, key: "a")
        let peer = doc.snapshot.fork()
        let theirs = try makeChange(peer, key: "b")

        XCTAssertEqual(doc.missingChanges(for: peer.heads), [theirs.hash])
        try doc.merge(peer.snapshot)
        XCTAssertEqual(doc.missingChanges(for: peer.heads), [])
    }

    // MARK: Decoding a change

    func testAChangeDecodesFromItsBytes() throws {
        let doc = Document(author: alice)
        let change = try makeChange(doc, message: "hello")

        let decoded = try Change(bytes: change.bytes)
        XCTAssertEqual(decoded, change)
        XCTAssertEqual(decoded.message, "hello")
        XCTAssertEqual(decoded.actorID, doc.actor)
        XCTAssertEqual(decoded.recordedAuthor, alice)
    }

    func testDecodingInvalidBytesThrows() {
        XCTAssertThrowsError(try Change(bytes: Data([1, 2, 3]))) { error in
            XCTAssertTrue(error is AutomergeError, "\(error)")
            XCTAssertNotNil((error as? AutomergeError)?.errorDescription)
        }
        XCTAssertThrowsError(try Change(bytes: Data())) { error in
            XCTAssertTrue(error is AutomergeError, "\(error)")
        }
    }

    func testDecodingASavedDocumentThrows() throws {
        let doc = Document()
        try makeChange(doc)
        XCTAssertThrowsError(try Change(bytes: doc.snapshot.save())) { error in
            XCTAssertTrue(error is AutomergeError, "\(error)")
        }
    }
}
