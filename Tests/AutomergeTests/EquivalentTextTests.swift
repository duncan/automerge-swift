import Automerge
import Foundation
import Testing

private let composed = "é"
private let decomposed = "e\u{301}"

private func bytes(_ strings: [String]) -> [[UInt8]] { strings.map { Array($0.utf8) } }

/// Strings that are equal in Swift can have different scalars, and Automerge tells them apart.
@Suite struct EquivalentTextTests {
    @Test func updatingAMapReplacesAnEquivalentKey() throws {
        let document = Document()
        try document.change { try $0.set(decomposed, to: 1) }
        try document.change { try $0.update(.root, to: [composed: 2]) }
        #expect(try bytes(document.snapshot.keys()) == bytes([composed]))
        #expect(try document.snapshot[composed]?.intValue == 2)
    }

    @Test func updatingChangesTheSpellingOfValuesAndNestedKeys() throws {
        let document = Document()
        let list = try document.change { edit in
            try edit.set("name", to: .string(decomposed))
            try edit.makeText("body", decomposed)
            return try edit.makeList("list", [[decomposed: 1]])
        }.result
        try document.change { edit in
            try edit.update(.root, to: [
                "name": .string(composed), "body": .text(composed), "list": [[composed: 1]],
            ])
        }
        let snapshot = document.snapshot
        #expect(try bytes([#require(snapshot["name"]?.stringValue)]) == bytes([composed]))
        #expect(try bytes([snapshot.string(of: #require(snapshot["body"]?.textID))]) == bytes([composed]))
        let map = try #require(snapshot[0, in: list]?.mapID)
        #expect(try bytes(snapshot.keys(in: map)) == bytes([composed]))
    }

    private func marked() throws -> (Document, TextID) {
        let document = Document()
        let text = try document.change { edit in
            let text = try edit.makeText("body", "abc")
            try edit.mark(0 ..< 3, name: composed, value: 1, in: text)
            try edit.mark(0 ..< 3, name: decomposed, value: 2, in: text)
            return text
        }.result
        return (document, text)
    }

    @Test func readingEquivalentMarkNamesByNameThrows() throws {
        let (document, text) = try marked()
        #expect(throws: AutomergeError.self) { try document.snapshot.spans(in: text) }
        #expect(throws: AutomergeError.self) { try document.snapshot.marks(at: 0, in: text) }
        #expect(try document.snapshot.marks(in: text).count == 2)
    }

    @Test func patchesReportEveryEquivalentMark() throws {
        let (document, text) = try marked()
        let event = try document.change { try $0.insert("XY", at: 1, in: text) }.event
        for _ in 0 ..< 10 {
            let patches = try event.patches()
            #expect(patches.count == 2)
            #expect(patches.first?.action == .insertText("XY", at: 1, marks: [composed: 2]))
            guard case let .mark(marks) = patches.last?.action else { Issue.record("No mark patch"); return }
            #expect(marks == [Mark(1 ..< 3, name: composed, value: 1)])
            #expect(bytes(marks.map(\.name)) == bytes([composed]))
        }
    }

    @Test(arguments: [TextEncoding.unicodeScalar, .utf8, .utf16, .graphemeCluster])
    func patchesCoverTheWholeTextWithEquivalentMarks(encoding: TextEncoding) throws {
        let source = Document()
        let text = try source.change { try $0.makeText("body", "start ") }.result
        let before = source.heads
        try source.change { edit in
            try edit.replace(0 ..< 1, with: "", in: text)
            try edit.append("a\(decomposed)b", to: text)
            try edit.mark(5 ..< 9, name: composed, value: 1, in: text)
            try edit.mark(5 ..< 9, name: decomposed, value: 2, in: text)
        }
        let snapshot = try Document(source.save(), textEncoding: encoding).snapshot
        let expected = try #require(snapshot.marks(in: text).first { Array($0.name.utf8) == Array(composed.utf8) })
        let marks = try snapshot.patches(from: before).flatMap { patch in
            if case let .mark(marks) = patch.action { marks } else { [Mark]() }
        }
        #expect(marks == [expected])
    }

    @Test func recordsWithEquivalentIDsAreDifferent() throws {
        let document = Document()
        let users = try document.change {
            try $0.makeList("users", [["id": .string(decomposed), "name": "Alice"]])
        }.result
        let peer = document.snapshot.fork()
        let alice = try #require(peer.snapshot[0, in: users]?.mapID)
        try peer.change { try $0.set("note", to: "for Alice", in: alice) }
        try document.change {
            try $0.update(users, to: [
                ["id": .string(composed), "name": "Carol"], ["id": .string(decomposed), "name": "Alice"],
            ])
        }
        try document.merge(peer.snapshot)
        let records = try document.snapshot.contents(of: users)
        #expect(records.map { $0.mapValue?["name"] } == ["Carol", "Alice"])
        #expect(records.map { $0.mapValue?["note"] } == [nil, "for Alice"])
    }
}

@Suite struct ElementBoundaryTests {
    @Test(arguments: [TextEncoding.unicodeScalar, .utf16, .utf8, .graphemeCluster])
    func textWrittenByGraphemeCantBeSplit(encoding: TextEncoding) throws {
        let source = Document(textEncoding: .graphemeCluster)
        let text = try source.change { try $0.makeText("text", "A\(decomposed)B") }.result
        let document = try Document(source.save(), textEncoding: encoding)
        let length = try document.snapshot.count(of: text)
        for index in 2 ..< max(2, length - 1) {
            #expect(throws: AutomergeError.insideCharacter) {
                try document.change { try $0.replace(index ..< (index + 1), with: "X", in: text) }
            }
            #expect(throws: AutomergeError.insideCharacter) {
                try document.change { try $0.insert("X", at: index, in: text) }
            }
        }
        #expect(try document.snapshot.string(of: text) == "A\(decomposed)B")

        let copy = document.snapshot.fork()
        try copy.change { try $0.update(text, to: "AB") }
        #expect(try copy.snapshot.string(of: text) == "AB")
        try document.change { try $0.update(text, to: [.text("AxB", marks: ["bold": true])]) }
        #expect(try document.snapshot.spans(in: text) == [.text("AxB", marks: ["bold": true])])
    }

    @Test func aBlockMarkerIsEditedOnlyAtItsStart() throws {
        let document = Document(textEncoding: .utf8)
        let text = try document.change { edit in
            let text = try edit.makeText("body", "abc")
            try edit.insertBlock(["type": "heading"], at: 0, in: text)
            return text
        }.result
        for index in 1 ... 2 {
            #expect(throws: AutomergeError.insideCharacter) {
                try document.change { try $0.replaceBlock(at: index, with: ["type": "list"], in: text) }
            }
            #expect(throws: AutomergeError.insideCharacter) {
                try document.change { try $0.removeBlock(at: index, from: text) }
            }
        }
        try document.change { try $0.replaceBlock(at: 0, with: ["type": "list"], in: text) }
        #expect(try document.snapshot.spans(in: text) == [.block(["type": "list"]), .text("abc")])
    }
}
