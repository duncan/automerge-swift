import Automerge
import Foundation
import Testing

@Suite struct NestedReplaceTests {
    let document = Document()

    private func makeList(_ values: [AutomergeValue]) throws -> ListID {
        try document.change { try $0.makeList("list", values) }.result
    }

    @Test func insertsSeveralNestedValues() throws {
        let list = try makeList(["first", "last"])
        let values: [AutomergeValue] = [
            ["title": .text("Bread"), "tags": ["food", ["deep": true]]],
            [1, [2, .text("three")], [:]],
            .text("notes 👋🏽"),
            .counter(4),
            [], [:], .text(""),
        ]
        let event = try document.change { try $0.replace(1 ..< 1, with: values, in: list) }.event

        #expect(try event.snapshot.contents(of: list) == ["first"] + values + ["last"])
        #expect(try event.snapshot.changes().count == 2)
        #expect(try Document(event.snapshot.save()).snapshot.contents(of: list) == ["first"] + values + ["last"])
    }

    @Test func replacesARangeWithNestedValues() throws {
        let list = try makeList([1, ["old": .text("gone")], 3, 4])
        try document.change { try $0.replace(1 ..< 3, with: [["a": 1], .text("b"), ["c"]], in: list) }
        #expect(try document.snapshot.contents(of: list) == [1, ["a": 1], .text("b"), ["c"], 4])
        try document.change { try $0.replace(0 ..< 5, with: [["only": [1]]], in: list) }
        #expect(try document.snapshot.contents(of: list) == [["only": [1]]])
    }

    @Test func theNewObjectsCanBeEditedInTheSameTransaction() throws {
        let list = try makeList([])
        try document.change { edit in
            try edit.replace(0 ..< 0, with: [["n": 1], .text("helo")], in: list)
            let map = try #require(edit[0, in: list]?.mapID)
            let text = try #require(edit[1, in: list]?.textID)
            try edit.set("n", to: 2, in: map)
            try edit.insert("l", at: 3, in: text)
        }
        #expect(try document.snapshot.contents(of: list) == [["n": 2], .text("hello")])
    }

    @Test func mergesWithOtherPeoplesEdits() throws {
        let list = try makeList([["n": 1], "removed", ["n": 3]])
        let peer = document.snapshot.fork()
        let kept = try #require(peer.snapshot[2, in: list]?.mapID)
        try peer.change { try $0.set("n", to: 4, in: kept) }
        try document.change { try $0.replace(1 ..< 2, with: [["new": .text("a")], ["new": .text("b")]], in: list) }
        try document.merge(peer.snapshot)
        try peer.merge(document.snapshot)

        let expected: [AutomergeValue] = [["n": 1], ["new": .text("a")], ["new": .text("b")], ["n": 4]]
        #expect(try document.snapshot.contents(of: list) == expected)
        #expect(try peer.snapshot.contents(of: list) == expected)
    }

    @Test(arguments: [TextEncoding.unicodeScalar, .utf8, .utf16, .graphemeCluster])
    func nestedTextUsesTheDocumentsEncoding(_ encoding: TextEncoding) throws {
        let document = Document(textEncoding: encoding)
        let list = try document.change { try $0.makeList("list") }.result
        try document.change { try $0.replace(0 ..< 0, with: [.text("👨‍👩‍👧é"), ["t": .text("👋🏽")]], in: list) }
        #expect(try document.snapshot.contents(of: list) == [.text("👨‍👩‍👧é"), ["t": .text("👋🏽")]])
        // The same text, inserted by itself, takes up the same number of positions.
        let alone = try document.change { try $0.makeText("alone", "👨‍👩‍👧é") }.result
        let nested = try #require(document.snapshot[0, in: list]?.textID)
        #expect(try document.snapshot.count(of: nested) == document.snapshot.count(of: alone))
    }

    @Test func anInvalidValueUndoesTheWholeEdit() throws {
        let list = try makeList([1, 2, 3])
        let unstorable = AutomergeValue.timestamp(Date(timeIntervalSince1970: .infinity))
        var edit = document.begin()
        try edit.append("kept", to: list)
        #expect(throws: AutomergeError.self) {
            try edit.replace(0 ..< 2, with: [["ok": .text("a")], ["bad": [unstorable]], "b"], in: list)
        }
        #expect(throws: AutomergeError.indexOutOfRange) { try edit.replace(3 ..< 5, with: [["a": 1]], in: list) }
        #expect(throws: AutomergeError.indexOutOfRange) { try edit.replace(5 ..< 5, with: [["a": 1]], in: list) }
        #expect(try edit.contents(of: list) == [1, 2, 3, "kept"])
        edit.commit()
        #expect(try document.snapshot.contents(of: list) == [1, 2, 3, "kept"])
    }

    @Test func aFailureLaterInAnAttemptUndoesTheNestedValues() throws {
        let list = try makeList([1])
        try document.change { edit in
            try edit.replace(0 ..< 0, with: [["a": .text("b")]], in: list)
            #expect(throws: Stop.self) {
                try edit.attempt {
                    try $0.replace(0 ..< 2, with: [["c": ["d"]], .text("e")], in: list)
                    throw Stop()
                }
            }
        }
        #expect(try document.snapshot.contents(of: list) == [["a": .text("b")], 1])
    }

    /// Each of these has to compile without saying which type of array it is.
    @Test func scalarsStillWork() throws {
        let list = try makeList(["x"])
        let scalars: [ScalarValue] = [.int(1), .string("a")]
        try document.change { edit in
            try edit.replace(0 ..< 1, with: scalars, in: list)
            try edit.replace(2 ..< 2, with: [.int(2), .null], in: list)
            try edit.replace(4 ..< 4, with: ["b", 3, true], in: list)
            try edit.replace(4 ..< 4, with: ["mixed", [1], .counter(1)], in: list)
            try edit.replace(0 ..< 1, with: [], in: list)
            try edit.replace(0 ..< 0, with: scalars.map { .scalar($0) }, in: list)
        }
        #expect(
            try document.snapshot.contents(of: list)
                == [1, "a", "a", 2, .null, "mixed", [1], .counter(1), "b", 3, true])
    }
}
