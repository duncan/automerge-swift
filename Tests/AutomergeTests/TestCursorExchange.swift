@testable import Automerge
import XCTest

final class CursorExchangeTests: XCTestCase {
    private func textDocument(_ string: String) throws -> (Document, ObjId) {
        let doc = Document()
        doc.actor = try XCTUnwrap(ActorId(data: Data([0xAA])))
        let text = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: string)
        return (doc, text)
    }

    func testCursorsUseTheFormOfTheOtherLibraries() throws {
        let (doc, text) = try textDocument("ABC")
        // The text object is the first operation, so B is the third.
        XCTAssertEqual(try doc.cursor(obj: text, position: 1).description, "3@aa")
        XCTAssertEqual(try doc.cursor(obj: text, position: 1, move: .before).description, "-3@aa")
        XCTAssertEqual(try doc.cursor(obj: text, position: 3).description, "e")
    }

    func testACursorReadBackFollowsItsElementInAnotherCopy() throws {
        let (doc, text) = try textDocument("ABC")
        for move in [MoveCursor.before, .after] {
            let cursor = try doc.cursor(obj: text, position: 1, move: move)
            let restored = try XCTUnwrap(Cursor(cursor.description))
            XCTAssertEqual(restored, cursor)

            let copy = try Document(doc.save())
            try copy.spliceText(obj: text, start: 0, delete: 0, value: "ZZ")
            XCTAssertEqual(try copy.position(obj: text, cursor: restored), 3)
            try copy.spliceText(obj: text, start: 3, delete: 1)
            XCTAssertEqual(try copy.position(obj: text, cursor: restored), move == .before ? 2 : 3)
        }
    }

    func testStartAndEndCursors() throws {
        let (doc, text) = try textDocument("ABC")
        XCTAssertEqual(try doc.position(obj: text, cursor: XCTUnwrap(Cursor("s"))), 0)
        XCTAssertEqual(try doc.position(obj: text, cursor: XCTUnwrap(Cursor("e"))), 3)
    }

    func testCursorsAreCodableAsText() throws {
        let (doc, text) = try textDocument("ABC")
        let cursor = try doc.cursor(obj: text, position: 1)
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
        try doc.mark(obj: text, start: 0, end: 2, expand: .both, name: "bold", value: .Boolean(true))
        _ = try doc.splitBlock(obj: text, index: 1)
        let list = try doc.putObject(obj: ObjId.ROOT, key: "list", ty: .List)
        try doc.insert(obj: list, index: 0, value: .Counter(1))
        try doc.increment(obj: list, index: 0, by: 2)
        let map = try doc.putObject(obj: ObjId.ROOT, key: "map", ty: .Map)
        let past = doc.heads()
        try doc.delete(obj: list, index: 0)
        try doc.spliceText(obj: text, start: 0, delete: 2)

        func position(_ string: String, _ length: UInt64, _ lookUp: () throws -> UInt64) {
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
                for obj in [text, list, map, ObjId.ROOT] {
                    for heads in [past, doc.heads(), []] {
                        position(string, doc.lengthAt(obj: obj, heads: heads)) {
                            try doc.position(obj: obj, cursor: cursor, heads: heads)
                        }
                    }
                    position(string, doc.length(obj: obj)) { try doc.position(obj: obj, cursor: cursor) }
                }
            }
        }
        XCTAssertThrowsError(try doc.position(obj: text, cursor: XCTUnwrap(Cursor("3@bb"))))
    }
}
