@testable import Automerge
import XCTest

class ElementIDsTestCase: XCTestCase {
    func testElementIDsFindEachCharacter() throws {
        let doc = Document()
        try doc.setActor(ActorID(data: Data([0xAB, 0xCD]))!)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }

        let ids = try doc.snapshot.elementIDs(0 ..< 3, in: text)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertEqual(ids.map(\.actor), Array(repeating: doc.actor, count: 3))
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, 1, 2])
        XCTAssertEqual(ids[0].description, "\(ids[0].counter)@abcd")

        try doc.change { try $0.insert("xy", at: 0, in: text) }
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [2, 3, 4])
        XCTAssertEqual(try doc.snapshot.elementIDs(2 ..< 5, in: text), ids)
    }

    func testRemovingAnInsertionLeavesTextTypedInsideIt() throws {
        // The fork's actor sorts first, so merging it moves the document's own actor to a later index.
        let doc = Document()
        try doc.setActor(ActorID(data: Data(repeating: 0xFF, count: 16))!)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("Notes: ", at: 0, in: text) }
        try doc.change { try $0.insert("hello", at: 7, in: text) }
        let inserted = try doc.snapshot.elementIDs(7 ..< 12, in: text)

        let fork = doc.snapshot.fork()
        try fork.setActor(ActorID(data: Data(repeating: 0x00, count: 16))!)
        try fork.change { try $0.insert("XY", at: 9, in: text) }
        try doc.merge(fork.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Notes: heXYllo")

        let positions = try inserted.compactMap { try doc.snapshot.position(of: $0, in: text) }
        XCTAssertEqual(positions, [7, 8, 11, 12, 13])
        for position in positions.reversed() {
            try doc.change { try $0.remove(position..<(position + 1), from: text) }
        }
        XCTAssertEqual(try doc.snapshot.string(of: text), "Notes: XY")
    }

    func testElementIDsCountInTheTextEncoding() throws {
        let doc = Document(textEncoding: .utf16)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("a😀b", at: 0, in: text) }

        let ids = try doc.snapshot.elementIDs(0 ..< 4, in: text)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, 1, 3])
        // A range that starts or ends inside the surrogate pair includes the whole character.
        XCTAssertEqual(try doc.snapshot.elementIDs(2 ..< 3, in: text), [ids[1]])
        XCTAssertEqual(try doc.snapshot.elementIDs(0 ..< 2, in: text), [ids[0], ids[1]])
        XCTAssertEqual(try doc.snapshot.elementIDs(2 ..< 4, in: text), [ids[1], ids[2]])
    }

    func testEachUnicodeScalarIsOneElement() throws {
        // A combining accent and a flag are each one Character, but two Unicode scalars.
        let doc = Document(textEncoding: .utf16)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("e\u{301}🇫🇮", at: 0, in: text) }

        let ids = try doc.snapshot.elementIDs(0 ..< 6, in: text)
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, 1, 2, 4])
    }

    func testElementIDsIgnoreTheRangePastTheEnd() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("ab", at: 0, in: text) }

        XCTAssertEqual(try doc.snapshot.elementIDs(1 ..< 10, in: text).count, 1)
        XCTAssertEqual(try doc.snapshot.elementIDs(2 ..< 10, in: text), [])
        XCTAssertEqual(try doc.snapshot.elementIDs(5 ..< 10, in: text), [])
        XCTAssertEqual(try doc.snapshot.elementIDs(1 ..< 1, in: text), [])
    }

    func testPositionOfADeletedElementIsNil() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }
        let ids = try doc.snapshot.elementIDs(0 ..< 3, in: text)

        try doc.change { try $0.remove(1..<2, from: text) }
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, nil, 1])

        try doc.change { try $0.remove(1..<2, from: text) }
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, nil, nil])
    }

    func testElementIDsInArrays() throws {
        let doc = Document()
        let list = try doc.change { try $0.makeList("list") }.result
        try doc.change { try $0.replace(0..<0, with: [.int(1), .int(2), .int(3)], in: list) }
        let ids = try doc.snapshot.elementIDs(0 ..< 3, in: list)
        XCTAssertEqual(ids.count, 3)

        try doc.change { try $0.insert(.int(0), at: 0, in: list) }
        XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: list) }, [1, 2, 3])

        // Setting a new value at an index gives that element a new identifier.
        try doc.change { try $0.set(at: 2, to: .int(20), in: list) }
        XCTAssertNil(try doc.snapshot.position(of: ids[1], in: list))
        let replaced = try XCTUnwrap(doc.snapshot.elementIDs(2 ..< 3, in: list).first)
        XCTAssertNotEqual(replaced, ids[1])
        XCTAssertEqual(try doc.snapshot.position(of: replaced, in: list), 2)
    }

    func testPositionInAnotherObjectIsNil() throws {
        let doc = Document()
        let first = try doc.change { try $0.makeText("first") }.result
        let second = try doc.change { try $0.makeText("second") }.result
        try doc.change { try $0.insert("a", at: 0, in: first) }
        try doc.change { try $0.insert("b", at: 0, in: second) }
        let id = try XCTUnwrap(doc.snapshot.elementIDs(0 ..< 1, in: first).first)

        XCTAssertEqual(try doc.snapshot.position(of: id, in: first), 0)
        XCTAssertNil(try doc.snapshot.position(of: id, in: second))
        XCTAssertNil(try doc.snapshot(at: doc.heads).position(of: id, in: second))
    }

    func testElementIDsTakeRangesBeyondThirtyTwoBits() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("ab", at: 0, in: text) }
        let beyond = Int(UInt32.max) + 1

        XCTAssertEqual(try doc.snapshot.elementIDs(0 ..< beyond, in: text).count, 2)
        XCTAssertEqual(try doc.snapshot.elementIDs(beyond ..< beyond + 1, in: text), [])
        XCTAssertEqual(try doc.snapshot.elementIDs(0 ..< Int.max, in: text).count, 2)
    }

    func testElementIDsStayEqualAcrossMerges() throws {
        // The fork's actor sorts first, so merging it changes the index of the document's own actor, which the
        // object identifiers' bytes include.
        let doc = Document()
        try doc.setActor(ActorID(data: Data(repeating: 0xFF, count: 16))!)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("ab", at: 0, in: text) }
        let before = try doc.snapshot.elementIDs(0 ..< 2, in: text)

        let fork = doc.snapshot.fork()
        try fork.setActor(ActorID(data: Data(repeating: 0x00, count: 16))!)
        try fork.change { try $0.insert("x", at: 0, in: text) }
        try doc.merge(fork.snapshot)

        let after = try doc.snapshot.elementIDs(1 ..< 3, in: text)
        XCTAssertEqual(after, before)
        XCTAssertEqual(Set(after), Set(before))
        XCTAssertEqual(try before.map { try doc.snapshot.position(of: $0, in: text) }, [1, 2])
    }

    func testElementIDsAtHeads() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }
        let heads = doc.heads
        let ids = try doc.snapshot.elementIDs(0 ..< 3, in: text)

        try doc.change { try $0.replace(0..<2, with: "x", in: text) }
        let added = try XCTUnwrap(doc.snapshot.elementIDs(0 ..< 1, in: text).first)

        XCTAssertEqual(try doc.snapshot(at: heads).elementIDs(0 ..< 3, in: text), ids)
        XCTAssertEqual(try doc.snapshot(at: heads).position(of: ids[1], in: text), 1)
        XCTAssertNil(try doc.snapshot.position(of: ids[1], in: text))
        XCTAssertEqual(try doc.snapshot.position(of: ids[2], in: text), 1)
        XCTAssertNil(try doc.snapshot(at: heads).position(of: added, in: text))
    }
}
