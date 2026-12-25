@testable import Automerge
import XCTest

final class CursorExchangeTests: XCTestCase {
    private func textDocument(_ string: String) throws -> (Document, TextID) {
        let doc = Document()
        try doc.setActor(try XCTUnwrap(ActorID(data: Data([0xAA]))))
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert(string, at: 0, in: text) }
        return (doc, text)
    }

    func testCursorsUseTheFormOfTheOtherLibraries() throws {
        let (doc, text) = try textDocument("ABC")
        // The text object is the first operation, so B is the third.
        XCTAssertEqual(try doc.snapshot.cursor(at: 1, in: text).description, "3@aa")
        XCTAssertEqual(try doc.snapshot.cursor(at: 1, in: text, bias: .before).description, "-3@aa")
        XCTAssertEqual(try doc.snapshot.cursor(at: 3, in: text).description, "e")
    }

    func testACursorReadBackFollowsItsElementInAnotherCopy() throws {
        let (doc, text) = try textDocument("ABC")
        for move in [CursorBias.before, .after] {
            let cursor = try doc.snapshot.cursor(at: 1, in: text, bias: move)
            let restored = try XCTUnwrap(Cursor(cursor.description))
            XCTAssertEqual(restored, cursor)

            let copy = try Document(doc.snapshot.save())
            try copy.change { try $0.insert("ZZ", at: 0, in: text) }
            XCTAssertEqual(try copy.snapshot.position(of: restored, in: text), 3)
            try copy.change { try $0.remove(3..<4, from: text) }
            XCTAssertEqual(try copy.snapshot.position(of: restored, in: text), move == .before ? 2 : 3)
        }
    }

    func testStartAndEndCursors() throws {
        let (doc, text) = try textDocument("ABC")
        XCTAssertEqual(try doc.snapshot.position(of: XCTUnwrap(Cursor("s")), in: text), 0)
        XCTAssertEqual(try doc.snapshot.position(of: XCTUnwrap(Cursor("e")), in: text), 3)
    }

    func testCursorsAreCodableAsText() throws {
        let (doc, text) = try textDocument("ABC")
        let cursor = try doc.snapshot.cursor(at: 1, in: text)
        let data = try JSONEncoder().encode([cursor])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["3@aa"]"#)
        XCTAssertEqual(try JSONDecoder().decode([Cursor].self, from: data), [cursor])
        XCTAssertThrowsError(try JSONDecoder().decode([Cursor].self, from: Data(#"["nope"]"#.utf8))) { error in
            XCTAssertTrue(error is DecodingError)
        }
    }

    func testTextThatIsNotACursorIsRefused() {
        for string in ["", "x", "3", "@aa", "3@zz", "é3@aa", "💡", "4294967296@aa", "03010203"] {
            XCTAssertNil(Cursor(string), string)
        }
    }

    /// A cursor can come from anywhere, so any of them has to give a position or an ordinary error. A panic in the
    /// core arrives as an error too, so tell them apart.
    func testAnyCursorIsSafeToLookUpInAnyObject() throws {
        let (doc, text) = try textDocument("ABC")
        try doc.change { try $0.mark(0..<2, name: "bold", value: .bool(true), expand: .both, in: text) }
        _ = try doc.change { try $0.insertBlock(at: 1, in: text) }.result
        let list = try doc.change { try $0.makeList("list") }.result
        try doc.change { try $0.insert(.counter(1), at: 0, in: list) }
        try doc.change { try $0.increment(at: 0, by: 2, in: list) }
        let past = doc.heads
        try doc.change { try $0.remove(at: 0, from: list) }
        try doc.change { try $0.remove(0..<2, from: text) }

        func position(_ string: String, _ length: Int, _ lookUp: () throws -> Int) {
            do {
                let position = try lookUp()
                XCTAssertLessThanOrEqual(position, length, string)
            } catch {
                XCTAssertFalse("\(error)".contains("failed unexpectedly"), "\(string): \(error)")
            }
        }
        for id in ["3@bb", "3@", "4294967295@aa"] + (0...30).map({ "\($0)@aa" }) {
            for string in [id, "-" + id] {
                let cursor = try XCTUnwrap(Cursor(string), string)
                for heads in [past, doc.heads, .empty] {
                    let version = try doc.snapshot(at: heads)
                    let lengths = try? (version.count(of: text), version.count(of: list))
                    position(string, lengths?.0 ?? 0) { try version.position(of: cursor, in: text) }
                    position(string, lengths?.1 ?? 0) { try version.position(of: cursor, in: list) }
                }
            }
        }
        XCTAssertThrowsError(try doc.snapshot.position(of: XCTUnwrap(Cursor("3@bb")), in: text))
    }
}
