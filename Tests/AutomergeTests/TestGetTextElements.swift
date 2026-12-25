@testable import Automerge
import XCTest

class GetTextElementsTestCase: XCTestCase {
    func testGetTextElements() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hé😀", at: 0, in: text) }

        XCTAssertEqual(try doc.snapshot[0, in: text], .scalar(.string("h")))
        XCTAssertEqual(try doc.snapshot[1, in: text], .scalar(.string("é")))
        XCTAssertEqual(try doc.snapshot[2, in: text], .scalar(.string("😀")))
        XCTAssertNil(try doc.snapshot[3, in: text])
    }

    func testGetTextElementsCountInTheTextEncoding() throws {
        let doc = Document(textEncoding: .utf16)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("a😀b", at: 0, in: text) }

        XCTAssertEqual(try doc.snapshot[0, in: text], .scalar(.string("a")))
        // Both halves of the surrogate pair return the whole character.
        XCTAssertEqual(try doc.snapshot[1, in: text], .scalar(.string("😀")))
        XCTAssertEqual(try doc.snapshot[2, in: text], .scalar(.string("😀")))
        XCTAssertEqual(try doc.snapshot[3, in: text], .scalar(.string("b")))
        XCTAssertNil(try doc.snapshot[4, in: text])
    }

    func testGetTextElementsAtHeads() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }
        let heads = doc.heads
        try doc.change { try $0.replace(0..<1, with: "x", in: text) }

        XCTAssertEqual(try doc.snapshot[0, in: text], .scalar(.string("x")))
        XCTAssertEqual(try doc.snapshot(at: heads)[0, in: text], .scalar(.string("a")))
    }

    func testGetBlockMarker() throws {
        let doc = Document(textEncoding: .utf16)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("😀ab", at: 0, in: text) }
        let block = try doc.change { try $0.insertBlock([
            "type": .scalar(.string("heading")), "parents": .list([]), "attrs": .map([:]),
        ], at: 2, in: text) }.result
        let heads = doc.heads
        try doc.change { try $0.set("type", to: .string("paragraph"), in: block) }

        XCTAssertEqual(try doc.snapshot[2, in: text], .map(block))
        XCTAssertEqual(try doc.snapshot(at: heads)[2, in: text], .map(block))
        XCTAssertEqual(try doc.snapshot["type", in: block], .scalar(.string("paragraph")))
        XCTAssertEqual(try doc.snapshot[3, in: text], .scalar(.string("a")))
    }
}
