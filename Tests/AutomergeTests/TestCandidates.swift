import Automerge
import XCTest

class CandidatesTestCase: XCTestCase {
    private func document(actor: UInt8) throws -> Document {
        let doc = Document()
        try doc.setActor(ActorID(data: Data([actor]))!)
        return doc
    }

    private func fork(_ doc: Document, actor: UInt8) throws -> Document {
        let copy = doc.snapshot.fork()
        try copy.setActor(ActorID(data: Data([actor]))!)
        return copy
    }

    func testConflictingKeyReturnsEveryValueWithItsOperation() throws {
        let doc = try document(actor: 0xAA)
        try doc.change { try $0.set("key", to: .string("first")) }
        let other = try fork(doc, actor: 0xBB)
        try doc.change { try $0.set("key", to: .string("ours")) }
        try other.change { try $0.set("key", to: .string("theirs")) }
        try doc.merge(other.snapshot)

        let candidates = try doc.snapshot.candidates("key")
        XCTAssertEqual(candidates.map(\.id.description), ["2@aa", "2@bb"])
        XCTAssertEqual(candidates.map(\.value), [.scalar(.string("ours")), .scalar(.string("theirs"))])
        XCTAssertEqual(candidates.map(\.id.actor), [doc.actor, other.actor])
        XCTAssertEqual(candidates.last?.value, try doc.snapshot["key"])

        // The other copy sees the same candidates.
        try other.merge(doc.snapshot)
        XCTAssertEqual(try other.snapshot.candidates("key"), candidates)
    }

    func testEqualValuesStaySeparate() throws {
        let doc = try document(actor: 0xAA)
        let other = try fork(doc, actor: 0xBB)
        for (doc, key) in [(doc, "same"), (other, "same")] {
            try doc.change { try $0.set(key, to: .int(1)) }
        }
        // These two spellings of "é" are equal as Swift strings.
        try doc.change { try $0.set("accent", to: .string("\u{e9}")) }
        try other.change { try $0.set("accent", to: .string("e\u{301}")) }
        try doc.merge(other.snapshot)

        XCTAssertEqual(try Set(doc.snapshot.candidates("same").map(\.value)).count, 1)
        XCTAssertEqual(try doc.snapshot.candidates("same").map(\.id.description), ["1@aa", "1@bb"])
        let scalars = try doc.snapshot.candidates("accent").map { candidate -> Int in
            guard case .scalar(.string(let string)) = candidate.value else { return 0 }
            return string.unicodeScalars.count
        }
        XCTAssertEqual(scalars, [1, 2])
    }

    func testListIndexAndPastHeads() throws {
        let doc = try document(actor: 0xAA)
        let list = try doc.change { try $0.makeList("list") }.result
        try doc.change { try $0.insert(.int(0), at: 0, in: list) }
        let start = doc.heads
        let other = try fork(doc, actor: 0xBB)
        try doc.change { try $0.set(at: 0, to: .int(1), in: list) }
        let map = try other.change { edit in
            try edit.set(at: 0, to: .map([:]), in: list)
            return try edit[0, in: list]
        }.result
        try doc.merge(other.snapshot)
        let conflicted = doc.heads
        try doc.change { try $0.set(at: 0, to: .int(3), in: list) }
        try doc.change { try $0.set("key", to: .int(4)) }

        XCTAssertEqual(try doc.snapshot.candidates(at: 0, in: list).map(\.value), [.scalar(.int(3))])
        XCTAssertEqual(try doc.snapshot(at: start).candidates(at: 0, in: list).map(\.value), [.scalar(.int(0))])
        let candidates = try doc.snapshot(at: conflicted).candidates(at: 0, in: list)
        XCTAssertEqual(candidates.map(\.value), [.scalar(.int(1)), try XCTUnwrap(map)])
        XCTAssertEqual(candidates.map(\.id.description), ["3@aa", "3@bb"])

        XCTAssertEqual(try doc.snapshot.candidates("key").count, 1)
        XCTAssertEqual(try doc.snapshot(at: conflicted).candidates("key"), [])
    }

    func testNothingThere() throws {
        let doc = try document(actor: 0xAA)
        let list = try doc.change { try $0.makeList("list") }.result
        XCTAssertEqual(try doc.snapshot.candidates("missing"), [])
        XCTAssertEqual(try doc.snapshot.candidates(at: 0, in: list), [])
    }
}
