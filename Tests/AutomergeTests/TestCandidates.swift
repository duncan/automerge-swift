import Automerge
import XCTest

class CandidatesTestCase: XCTestCase {
    private func document(actor: UInt8) -> Document {
        let doc = Document()
        doc.actor = ActorId(data: Data([actor]))!
        return doc
    }

    private func fork(_ doc: Document, actor: UInt8) -> Document {
        let copy = doc.fork()
        copy.actor = ActorId(data: Data([actor]))!
        return copy
    }

    func testConflictingKeyReturnsEveryValueWithItsOperation() throws {
        let doc = document(actor: 0xAA)
        try doc.put(obj: .ROOT, key: "key", value: .String("first"))
        let other = fork(doc, actor: 0xBB)
        try doc.put(obj: .ROOT, key: "key", value: .String("ours"))
        try other.put(obj: .ROOT, key: "key", value: .String("theirs"))
        try doc.merge(other: other)

        let candidates = try doc.candidates(obj: .ROOT, key: "key")
        XCTAssertEqual(candidates.map(\.id.description), ["2@aa", "2@bb"])
        XCTAssertEqual(candidates.map(\.value), [.Scalar(.String("ours")), .Scalar(.String("theirs"))])
        XCTAssertEqual(candidates.map(\.id.actor), [doc.actor, other.actor])
        XCTAssertEqual(candidates.last?.value, try doc.get(obj: .ROOT, key: "key"))

        // The other copy sees the same candidates.
        try other.merge(other: doc)
        XCTAssertEqual(try other.candidates(obj: .ROOT, key: "key"), candidates)
    }

    func testEqualValuesStaySeparate() throws {
        let doc = document(actor: 0xAA)
        let other = fork(doc, actor: 0xBB)
        for (doc, key) in [(doc, "same"), (other, "same")] {
            try doc.put(obj: .ROOT, key: key, value: .Int(1))
        }
        // These two spellings of "é" are equal as Swift strings.
        try doc.put(obj: .ROOT, key: "accent", value: .String("\u{e9}"))
        try other.put(obj: .ROOT, key: "accent", value: .String("e\u{301}"))
        try doc.merge(other: other)

        XCTAssertEqual(try doc.getAll(obj: .ROOT, key: "same").count, 1)
        XCTAssertEqual(try doc.candidates(obj: .ROOT, key: "same").map(\.id.description), ["1@aa", "1@bb"])
        let scalars = try doc.candidates(obj: .ROOT, key: "accent").map { candidate -> Int in
            guard case .Scalar(.String(let string)) = candidate.value else { return 0 }
            return string.unicodeScalars.count
        }
        XCTAssertEqual(scalars, [1, 2])
    }

    func testListIndexAndPastHeads() throws {
        let doc = document(actor: 0xAA)
        let list = try doc.putObject(obj: .ROOT, key: "list", ty: .List)
        try doc.insert(obj: list, index: 0, value: .Int(0))
        let start = doc.heads()
        let other = fork(doc, actor: 0xBB)
        try doc.put(obj: list, index: 0, value: .Int(1))
        let map = try other.putObject(obj: list, index: 0, ty: .Map)
        try doc.merge(other: other)
        let conflicted = doc.heads()
        try doc.put(obj: list, index: 0, value: .Int(3))
        try doc.put(obj: .ROOT, key: "key", value: .Int(4))

        XCTAssertEqual(try doc.candidates(obj: list, index: 0).map(\.value), [.Scalar(.Int(3))])
        XCTAssertEqual(try doc.candidates(obj: list, index: 0, heads: start).map(\.value), [.Scalar(.Int(0))])
        let candidates = try doc.candidates(obj: list, index: 0, heads: conflicted)
        XCTAssertEqual(candidates.map(\.value), [.Scalar(.Int(1)), .Object(map, .Map)])
        XCTAssertEqual(candidates.map(\.id.description), ["3@aa", "3@bb"])

        XCTAssertEqual(try doc.candidates(obj: .ROOT, key: "key").count, 1)
        XCTAssertEqual(try doc.candidates(obj: .ROOT, key: "key", heads: conflicted), [])
    }

    func testNothingThereAndWrongObject() throws {
        let doc = document(actor: 0xAA)
        let list = try doc.putObject(obj: .ROOT, key: "list", ty: .List)
        XCTAssertEqual(try doc.candidates(obj: .ROOT, key: "missing"), [])
        XCTAssertEqual(try doc.candidates(obj: list, index: 0), [])
        XCTAssertThrowsError(try doc.candidates(obj: list, key: "key"))
        XCTAssertThrowsError(try doc.candidates(obj: .ROOT, index: 0))
    }
}
