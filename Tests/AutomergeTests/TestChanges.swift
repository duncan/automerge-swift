import Automerge
import XCTest

class ChangeSetTests: XCTestCase {
    func testHeadsForNewDoc() {
        let doc = Document()

        // verify new document has an empty set of changes
        let heads = doc.heads
        XCTAssertTrue(heads.isEmpty)
    }

    func testIncrChangesForNewDoc() throws {
        let doc = Document()

        // verify new document has an empty set of changes
        let updates = try doc.snapshot.encodedChanges(since: .empty)
        XCTAssertTrue(updates.isEmpty)
    }

    func testIncrementalLoadEmptySet() throws {
        let doc = Document()
        let bytes = doc.snapshot.save()
        try doc.apply(Data())

        let heads = doc.heads
        XCTAssertTrue(heads.isEmpty)

        // verify no-op
        let data = doc.snapshot.save()
        XCTAssertEqual(bytes, data)
        // print(data.hexEncodedString())
    }

    func testDifferenceToPreviousCommit() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }

        let before = doc.heads
        try doc.change { try $0.insert(" World 👨‍👩‍👧‍👦", at: 5, in: textId) }

        let patches = try doc.snapshot(at: before).patches(from: doc.heads)
        let length = " World 👨‍👩‍👧‍👦".unicodeScalars.count
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches.first?.action, .removeRange(5 ..< 5 + length))
    }

    func testDifferenceSincePreviousCommit() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }

        let before = doc.heads
        try doc.change { try $0.insert(" World 👨‍👩‍👧‍👦", at: 5, in: textId) }

        let patches = try doc.snapshot.patches(from: before)
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches.first?.action, .insertText(" World 👨‍👩‍👧‍👦", at: 5, marks: [:]))
    }

    func testDifferenceBetweenTwoCommitsInHistory() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        let before = doc.heads
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }
        try doc.change { try $0.insert(" World 👨‍👩‍👧‍👦", at: 5, in: textId) }
        let after = doc.heads

        let patches = try doc.snapshot(at: after).patches(from: before)
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches.first?.action, .insertText("Hello World 👨‍👩‍👧‍👦", at: 0, marks: [:]))
    }

    func testDifferenceProperty_DifferenceBetweenCommitAndCurrent_DifferenceSinceCommit_ResultsEquals() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        let before = doc.heads
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }
        try doc.change { try $0.insert(" World 👨‍👩‍👧‍👦", at: 5, in: textId) }

        let patches1 = try doc.snapshot(at: doc.heads).patches(from: before)
        let patches2 = try doc.snapshot.patches(from: before)
        XCTAssertEqual(patches1.count, 1)
        XCTAssertEqual(patches1, patches2)
    }

    func testRelationBetweenChangeHashAndRaw() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        let doc1 = doc.snapshot.fork()
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }
        try doc1.change { try $0.insert(" World!", at: 0, in: textId) }
        try doc.merge(doc1.snapshot)

        let heads = doc.heads
        let restored = Heads(data: doc.heads.data)

        XCTAssertEqual(heads, restored)
    }

    func testChangeHash_SameHeads_ResultSameRawData() throws {
        let doc = Document()
        let textId = try! doc.change { try $0.makeText("text") }.result
        let doc1 = doc.snapshot.fork()
        let doc2 = doc.snapshot.fork()
        let doc3 = doc.snapshot.fork()
        try doc.change { try $0.insert("[0]", at: 0, in: textId) }
        try doc1.change { try $0.insert("[1]", at: 0, in: textId) }
        try doc2.change { try $0.insert("[2]", at: 0, in: textId) }
        try doc3.change { try $0.insert("[3]", at: 0, in: textId) }
        try doc.merge(doc1.snapshot)
        try doc.merge(doc2.snapshot)
        try doc.merge(doc3.snapshot)

        let rawHashes = (0 ..< 500).map { _ in doc.heads.data }

        XCTAssertEqual(Set(rawHashes).count, 1)
    }
}
