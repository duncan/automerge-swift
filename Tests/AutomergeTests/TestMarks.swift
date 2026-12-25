@testable import Automerge
import XCTest

class MarksTestCase: XCTestCase {
    func testCrudMarks() {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try! doc.change { try $0.insert("Hello marks", at: 0, in: text) }
        try! doc.change { try $0.mark(0..<5, name: "bold", value: ScalarValue.bool(true), expand: MarkExpansion.none, in: text) }
        let marks = try! doc.snapshot.marks(in: text)
        let expectedMarks = [
            Mark(0..<5, name: "bold", value: ScalarValue.bool(true)),
        ]
        XCTAssertEqual(marks, expectedMarks)

        // save the heads to read that version later
        let heads = doc.heads

        // Now remove the mark
        try! doc.change { try $0.mark(0..<5, name: "bold", value: ScalarValue.null, expand: MarkExpansion.none, in: text) }
        let marksAfterDelete = try! doc.snapshot.marks(in: text)
        XCTAssertEqual(marksAfterDelete.count, 0)

        // Now check that the earlier version still has the marks
        let marksAt = try! doc.snapshot(at: heads).marks(in: text)
        XCTAssertEqual(marksAt, expectedMarks)
    }

    func testMarkPatches() {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try! doc.change { try $0.insert("Hello marks", at: 0, in: text) }

        // Make the marks on a fork so we can see the marks in patches when we merge
        let fork = doc.snapshot.fork()
        try! fork.change { try $0.mark(0..<5, name: "bold", value: ScalarValue.bool(true), expand: MarkExpansion.none, in: text) }
        let patches = try! doc.merge(fork.snapshot).patches()
        let expectedMarks = [
            Mark(0..<5, name: "bold", value: ScalarValue.bool(true)),
        ]
        XCTAssertEqual(patches.map(\.action), [.mark(expectedMarks)])
        XCTAssertEqual(patches.map(\.object), [AnyObjectID(text)])
        XCTAssertEqual(patches.first?.path.map(\.prop), [.key("text")])

        // Now splice some text in the fork and make sure the splice patch contains the marks
        try! fork.change { try $0.insert("oo", at: 4, in: text) }
        let patchesAfterSplice = try! doc.merge(fork.snapshot).patches()
        XCTAssertEqual(patchesAfterSplice.map(\.action), [.insertText("oo", at: 4, marks: ["bold": .bool(true)])])
        XCTAssertEqual(patchesAfterSplice.map(\.object), [AnyObjectID(text)])
    }

    func testOverlappingMarks() throws {
        let doc = Document()
        let textId = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Hello World!", at: 0, in: textId) }
        try doc.change { try $0.mark(2..<5, name: "italic", value: .bool(true), expand: .both, in: textId) }
        try doc.change { try $0.mark(1..<5, name: "bold", value: .bool(true), expand: .both, in: textId) }

        let marks = try doc.snapshot.marks(in: textId)

        XCTAssertEqual(Set(marks), [
            Mark(1..<5, name: "bold", value: .bool(true)),
            Mark(2..<5, name: "italic", value: .bool(true)),
        ])
    }

    func testACursorFromAnotherDocumentThrows() throws {
        let doc = Document()
        let textId = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }

        let otherDoc = Document()
        let otherTextId = try otherDoc.change { try $0.makeText("text") }.result
        try otherDoc.change { try $0.insert("Hello World!", at: 0, in: otherTextId) }
        let foreignCursor = try otherDoc.snapshot.cursor(at: 8, in: otherTextId)

        // Previously a Rust panic, surfaced as an internal UniFFI error rather than a AutomergeError.
        XCTAssertThrowsError(try doc.snapshot.position(of: foreignCursor, in: textId)) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
    }

    func testACursorInAVersionBeforeItsElementThrows() throws {
        let doc = Document()
        let textId = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Hello", at: 0, in: textId) }
        let headsBeforeCursor = doc.heads

        try doc.change { try $0.insert(" World!", at: 5, in: textId) }
        let cursor = try doc.snapshot.cursor(at: 8, in: textId)

        XCTAssertThrowsError(
            try doc.snapshot(at: headsBeforeCursor).position(of: cursor, in: textId)
        ) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
    }
}
