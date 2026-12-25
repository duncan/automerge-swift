import Automerge
import Foundation
import XCTest

/// Asserts that `expression` throws a `AutomergeError`.
private func assertThrowsDocError<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertThrowsError(try expression(), message(), file: file, line: line) { error in
        XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)", file: file, line: line)
    }
}

/// Indices and counts too large for a 32-bit `usize`. On 32-bit targets such as WASM, these used to wrap
/// around to small numbers, so an insert at 2^32 inserted at index 0. They must behave like any other
/// index past the end.
class LargeIndexTests: XCTestCase {
    let indices: [Int] = [1 << 32, (1 << 32) + 1, Int(UInt32.max) + 3, .max]

    /// A document with a three-element list and the text "hello".
    struct Fixture {
        let doc = Document()
        let list: ListID
        let text: TextID

        init() throws {
            (list, text) = try doc.change { edit in
                try (edit.makeList("list", ["a", "b", "c"]), edit.makeText("text", "hello"))
            }.result
        }

        func listValues() throws -> [Value] {
            try doc.snapshot.values(in: list)
        }
    }

    func testWritingToAListAtAHugeIndexThrowsAndChangesNothing() throws {
        for index in indices {
            let f = try Fixture()
            let before = try f.listValues()
            assertThrowsDocError(try f.doc.change { try $0.insert(.int(1), at: index, in: f.list) }, "index \(index)")
            assertThrowsDocError(try f.doc.change { try $0.insertMap(at: index, in: f.list) }.result, "index \(index)")
            assertThrowsDocError(try f.doc.change { try $0.set(at: index, to: .int(1), in: f.list) }, "index \(index)")
            assertThrowsDocError(try f.doc.change { try $0.set(at: index, to: .map([:]), in: f.list) }, "index \(index)")
            assertThrowsDocError(try f.doc.change { try $0.remove(at: index, from: f.list) }, "index \(index)")
            assertThrowsDocError(try f.doc.change { try $0.increment(at: index, by: 1, in: f.list) }, "index \(index)")
            assertThrowsDocError(
                try f.doc.change { try $0.replace(index..<index, with: [.int(1)], in: f.list) },
                "index \(index)"
            )
            XCTAssertEqual(try f.listValues(), before, "index \(index)")
        }
    }

    func testReadingAListAtAHugeIndexFindsNothing() throws {
        for index in indices {
            let f = try Fixture()
            let heads = f.doc.heads
            XCTAssertNil(try f.doc.snapshot[index, in: f.list], "index \(index)")
            XCTAssertTrue(try Set(f.doc.snapshot.candidates(at: index, in: f.list).map(\.value)).isEmpty, "index \(index)")
            XCTAssertNil(try f.doc.snapshot(at: heads)[index, in: f.list], "index \(index)")
            XCTAssertTrue(try Set(f.doc.snapshot(at: heads).candidates(at: index, in: f.list).map(\.value)).isEmpty, "index \(index)")
        }
    }

    func testEditingTextAtAHugeIndexThrowsAndChangesNothing() throws {
        for index in indices {
            let f = try Fixture()
            assertThrowsDocError(try f.doc.change { try $0.insert("x", at: index, in: f.text) }, "index \(index)")
            assertThrowsDocError(
                try f.doc.change { try $0.mark(0..<index, name: "bold", value: .bool(true), expand: .none, in: f.text) },
                "index \(index)"
            )
            XCTAssertEqual(try f.doc.snapshot.string(of: f.text), "hello", "index \(index)")
            XCTAssertTrue(try f.doc.snapshot.marks(in: f.text).isEmpty, "index \(index)")
        }
    }

    func testCursorAtAHugePositionIsAtTheEndOfTheText() throws {
        for index in indices {
            let f = try Fixture()
            let cursor = try f.doc.snapshot.cursor(at: index, in: f.text)
            XCTAssertEqual(try f.doc.snapshot.position(of: cursor, in: f.text), 5, "index \(index)")
            try f.doc.change { try $0.insert("!", at: 5, in: f.text) }
            XCTAssertEqual(try f.doc.snapshot.position(of: cursor, in: f.text), 6, "index \(index)")
        }
    }

    func testReplacingARangePastTheEndThrowsAndChangesNothing() throws {
        let f = try Fixture()
        for end in [6, 1 << 32, Int.max] {
            assertThrowsDocError(try f.doc.change { try $0.replace(1 ..< end, with: [], in: f.list) })
            assertThrowsDocError(try f.doc.change { try $0.remove(1 ..< end, from: f.text) })
        }
        XCTAssertEqual(try f.listValues().count, 3)
        XCTAssertEqual(try f.doc.snapshot.string(of: f.text), "hello")
    }

    func testNegativePositionsThrow() throws {
        let f = try Fixture()
        assertThrowsDocError(try f.doc.change { try $0.replace(-1 ..< 0, with: [], in: f.list) })
        assertThrowsDocError(try f.doc.change { try $0.remove(Int.min ..< 0, from: f.text) })
        XCTAssertEqual(try f.listValues().count, 3)
        XCTAssertEqual(try f.doc.snapshot.string(of: f.text), "hello")
    }
}

class MarkBoundsTests: XCTestCase {
    /// automerge's `mark` applied the start of a mark whose end was past the end of the text before
    /// returning the error, leaving a mark over the rest of the text.
    func testMarkThatEndsPastTheEndOfTheTextThrowsAndAppliesNothing() throws {
        for end in [6, 10] {
            let doc = Document()
            let text = try doc.change { try $0.makeText("text") }.result
            try doc.change { try $0.insert("hello", at: 0, in: text) }
            let heads = doc.heads

            assertThrowsDocError(
                try doc.change { try $0.mark(0..<end, name: "bold", value: .bool(true), expand: .none, in: text) },
                "end \(end)"
            )
            XCTAssertTrue(try doc.snapshot.marks(in: text).isEmpty, "end \(end)")
            XCTAssertEqual(doc.heads, heads, "end \(end)")
        }
    }

    func testMarkThatEndsExactlyAtTheEndOfTheTextApplies() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello", at: 0, in: text) }
        try doc.change { try $0.mark(1..<5, name: "bold", value: .bool(true), expand: .none, in: text) }
        XCTAssertEqual(try doc.snapshot.marks(in: text), [Mark(1..<5, name: "bold", value: .bool(true))])
    }
}

class CursorAtHeadsTests: XCTestCase {
    /// The cursor used to be placed by comparing the position with the text's current length, so a
    /// position that was inside the text at `heads` became the end if the text had since shrunk.
    func testCursorAtEarlierHeadsPointsAtTheCharacterThatWasThereAfterTheTextShrinks() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello world", at: 0, in: text) }
        let heads = doc.heads
        try doc.change { try $0.remove(0..<6, from: text) }

        // "w" of "world".
        let cursor = try doc.snapshot(at: heads).cursor(at: 6, in: text)
        XCTAssertEqual(try doc.snapshot(at: heads).position(of: cursor, in: text), 6)
        XCTAssertEqual(try doc.snapshot.position(of: cursor, in: text), 0)
    }

    /// A position past the end of the text at `heads`, but inside it now, is the end at `heads`.
    func testCursorAtEarlierHeadsPastTheEndOfTheTextThenIsAtTheEndAfterTheTextGrows() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello", at: 0, in: text) }
        let heads = doc.heads
        try doc.change { try $0.insert(" world", at: 5, in: text) }

        let cursor = try doc.snapshot(at: heads).cursor(at: 8, in: text)
        XCTAssertEqual(try doc.snapshot(at: heads).position(of: cursor, in: text), 5)
    }
}
