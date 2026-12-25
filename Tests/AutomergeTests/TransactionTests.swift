import Automerge
import Foundation
import Testing

struct Stop: Error {}

@Suite struct TransactionTests {
    let document = Document()

    @Test func changeReturnsTheResultAndWhatChanged() throws {
        let before = document.heads
        let committed = try document.change { try $0.makeText("body", "hello") }
        #expect(committed.event.before == before)
        #expect(committed.event.after == document.heads)
        #expect(try document.snapshot.string(of: committed.result) == "hello")
        #expect(try committed.event.patches().map(\.object) == [AnyObjectID(.root), AnyObjectID(committed.result)])
    }

    @Test func changeStoresItsMessageAndDate() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try document.change(message: "note", at: date) { try $0.set("a", to: 1) }
        let change = try #require(document.snapshot.changes().last)
        #expect(change.message == "note")
        #expect(change.timestamp == date)
    }

    @Test func aChangeWithoutEditsIsEmpty() throws {
        let change = document.change { _ in }.event
        #expect(change.isEmpty)
        #expect(try change.patches().isEmpty)
        #expect(document.heads.isEmpty)
    }

    @Test func aChangeThatThrowsLeavesNothingBehind() throws {
        let body = try document.change { try $0.makeText("body", "hello") }.result
        let before = document.snapshot
        #expect(throws: Stop.self) {
            try document.change {
                try $0.replace(0 ..< 5, with: "gone", in: body)
                try $0.set("title", to: "two")
                throw Stop()
            }
        }
        #expect(document.heads == before.heads)
        #expect(try document.snapshot.contents() == ["body": .text("hello")])
        // The document can still be edited.
        try document.change { try $0.set("title", to: "three") }
        #expect(try document.snapshot["title"] == .scalar(.string("three")))
    }

    @Test func anOpenTransactionMakesOneChange() throws {
        let body = try document.change { try $0.makeText("body") }.result
        var typing = document.begin()
        for (i, letter) in "hello".enumerated() { try typing.replace(i ..< i, with: String(letter), in: body) }
        typing.commit()
        #expect(try document.snapshot.changes().count == 2)
        #expect(try document.snapshot.string(of: body) == "hello")
    }

    @Test func droppingATransactionRollsItBack() throws {
        let body = try document.change { try $0.makeText("body", "kept") }.result
        func abandon() throws {
            var typing = document.begin()
            try typing.replace(0 ..< 4, with: "gone", in: body)
            _ = try document.snapshot["body"]
        }
        try abandon()
        #expect(try document.snapshot.string(of: body) == "kept")
        #expect(try document.snapshot.changes().count == 1)
    }

    @Test func onlyTheTransactionSeesItsEdits() throws {
        let body = try document.change { try $0.makeText("body", "one") }.result
        var typing = document.begin()
        try typing.replace(3 ..< 3, with: " two", in: body)
        try typing.set("title", to: "new")
        #expect(try typing.string(of: body) == "one two")
        #expect(try document.snapshot.string(of: body) == "one")
        #expect(try document.snapshot["title"] == nil)
        #expect(try document.snapshot.keys() == ["body"])
        #expect(try document.snapshot.count(of: body) == 3)
        typing.commit()
        #expect(try document.snapshot["title"] == .scalar(.string("new")))
    }

    /// The engine commits an open transaction before it does any of these.
    @Test func usingASnapshotDoesNotCommitAnOpenTransaction() throws {
        let body = try document.change { try $0.makeText("body", "one") }.result
        let first = document.heads
        try document.change { try $0.replace(3 ..< 3, with: " two", in: body) }
        let second = document.heads
        let peer = Document()

        var typing = document.begin()
        try typing.replace(7 ..< 7, with: " three", in: body)
        let snapshot = document.snapshot
        #expect(snapshot.heads == second)
        #expect(try Document(snapshot.save()).snapshot.string(of: body) == "one two")
        #expect(try snapshot.fork().snapshot.string(of: body) == "one two")
        #expect(try snapshot.snapshot(at: first).fork().snapshot.string(of: body) == "one")
        #expect(try snapshot.patches(from: first).map(\.action) == [.insertText(" two", at: 3, marks: [:])])
        #expect(try snapshot.patches(from: first, in: body).count == 1)
        #expect(try snapshot.changes().count == 2)
        #expect(try snapshot.changes(since: first).count == 1)
        #expect(snapshot.contains(first))
        try peer.merge(snapshot)
        #expect(peer.heads == second)
        #expect(try peer.apply(snapshot.encodedChanges()).isEmpty)
        #expect(document.syncMessage(for: SyncState()) != nil)
        #expect(!document.isSynced(with: SyncState()))

        #expect(document.heads == second)
        #expect(try typing.string(of: body) == "one two three")
        typing.commit()
        #expect(try document.snapshot.changes().count == 3)
        #expect(try document.snapshot.string(of: body) == "one two three")
    }

    @Test func aTransactionStillRollsBackAfterItsDocumentIsSaved() throws {
        try document.change { try $0.set("a", to: 1) }
        func abandon() throws {
            var typing = document.begin()
            try typing.set("a", to: 2)
            _ = document.snapshot.save()
            _ = document.snapshot.fork()
            _ = document.syncMessage(for: SyncState())
        }
        try abandon()
        // An empty change makes the document look up its version again.
        document.addEmptyChange()
        #expect(try document.snapshot.contents() == ["a": 1])
        #expect(try document.snapshot.changes().count == 2)
    }

    // MARK: Undoing part of a transaction

    @Test func aFailedAttemptUndoesOnlyItsOwnEdits() throws {
        var body: TextID?
        try document.change { edit in
            let text = try edit.makeText("body", "a")
            body = text
            try edit.set("list", to: [1, ["x": .text("nested")]])
            try? edit.attempt { edit in
                try edit.replace(1 ..< 1, with: "b", in: text)
                try edit.remove("list")
                throw Stop()
            }
            #expect(try edit.string(of: text) == "a")
            // The ID made before the attempt still works after the edits are made again.
            try edit.replace(1 ..< 1, with: "c", in: text)
        }
        #expect(try document.snapshot.contents() == ["body": .text("ac"), "list": [1, ["x": .text("nested")]]])
        #expect(try document.snapshot.string(of: #require(body)) == "ac")
        #expect(try document.snapshot.changes().count == 1)
    }

    @Test func attemptsNest() throws {
        try document.change { edit in
            let result = try edit.attempt { edit in
                try edit.set("a", to: 1)
                try? edit.attempt { edit in
                    try edit.set("b", to: 2)
                    throw Stop()
                }
                try edit.set("c", to: 3)
                return "done"
            }
            #expect(result == "done")
        }
        #expect(try document.snapshot.contents() == ["a": 1, "c": 3])
    }

    @Test func editsMakeTheSameIDsWhenTheyAreMadeAgain() throws {
        var typing = document.begin()
        let body = try typing.makeText("body", "word")
        let ids = try typing.elementIDs(0 ..< 4, in: body)
        #expect(throws: Stop.self) { try typing.attempt { try $0.set("a", to: 1); throw Stop() } }
        #expect(try typing.elementIDs(0 ..< 4, in: body) == ids)
        typing.commit()
        #expect(try document.snapshot.elementIDs(0 ..< 4, in: body) == ids)
    }

    @Test func anEditThatThrowsChangesNothing() throws {
        let body = try document.change { try $0.makeText("body", "word") }.result
        try document.change { edit in
            try edit.set("before", to: true)
            let far = Date(timeIntervalSince1970: 1e300)
            #expect(throws: AutomergeError.dateOutOfRange) { try edit.set("date", to: .timestamp(far)) }
            #expect(throws: AutomergeError.dateOutOfRange) { try edit.insertBlock(["d": .timestamp(far)], at: 0, in: body) }
            #expect(throws: AutomergeError.indexOutOfRange) { try edit.remove(2 ..< 9, from: body) }
            #expect(throws: AutomergeError.indexOutOfRange) { try edit.remove(-1 ..< 1, from: body) }
            #expect(throws: AutomergeError.indexOutOfRange) { try edit.mark(1 ..< 9, name: "bold", value: .bool(true), in: body) }
            #expect(throws: AutomergeError.notACounter) { try edit.increment("before") }
            #expect(throws: AutomergeError.wrongObjectType) { try edit.removeBlock(at: 0, from: body) }
            try edit.set("after", to: true)
        }
        #expect(try document.snapshot.contents() == ["body": .text("word"), "before": true, "after": true])
        #expect(try document.snapshot.marks(in: body).isEmpty)
    }

    // MARK: Values

    @Test func nestedValuesRoundTrip() throws {
        let value: [String: AutomergeValue] = [
            "string": "s", "int": -1, "uint": .uint(2), "double": 1.5, "bool": true, "null": .null,
            "bytes": .bytes(Data([1, 2])), "count": .counter(3), "date": .timestamp(Date(timeIntervalSince1970: 1.5)),
            "text": .text("shared"), "list": [1, [2, "three"], ["deep": .text("x")]], "empty": .map([:]),
        ]
        try document.change { try $0.set("all", to: .map(value)) }
        #expect(try document.snapshot.contents() == ["all": .map(value)])
    }

    @Test func updateChangesOnlyWhatDiffers() throws {
        let map = try document.change { try $0.makeMap("m", ["title": .text("one"), "n": 1, "old": true]) }.result
        let peer = document.snapshot.fork()
        guard case let .text(title) = try document.snapshot["title", in: map] else { throw Stop() }
        try peer.change { try $0.replace(0 ..< 0, with: "zero ", in: title) }
        try document.change { try $0.update(map, to: ["title": .text("one two"), "n": 1, "new": true]) }
        try document.merge(peer.snapshot)
        #expect(try document.snapshot.contents(of: map) == ["title": .text("zero one two"), "n": 1, "new": true])
    }

    @Test func lists() throws {
        let list = try document.change { edit in
            let list = try edit.makeList("l", ["a", "b"])
            try edit.append("d", to: list)
            try edit.insert("c", at: 2, in: list)
            try edit.set(at: 0, to: "A", in: list)
            try edit.remove(at: 1, from: list)
            try edit.replace(1 ..< 2, with: [.int(1), .int(2)], in: list)
            let map = try edit.insertMap(["k": 1], at: 0, in: list)
            try edit.set("k", to: 2, in: map)
            try edit.append(.counter(1), to: list)
            try edit.increment(at: 5, by: 4, in: list)
            return list
        }.result
        #expect(try document.snapshot.contents(of: list) == [["k": 2], "A", 1, 2, "d", .counter(5)])
        #expect(try document.snapshot.count(of: list) == 6)
        #expect(try document.snapshot[9, in: list] == nil)
    }

    @Test func richText() throws {
        let body = try document.change { edit in
            let body = try edit.makeText("body", "ab")
            try edit.insertBlock(["type": "paragraph"], at: 0, in: body)
            try edit.mark(1 ..< 2, name: "bold", value: .bool(true), expand: .none, in: body)
            return body
        }.result
        #expect(try document.snapshot.spans(in: body) == [
            .block(["type": "paragraph"]), .text("a", marks: ["bold": .bool(true)]), .text("b"),
        ])
        #expect(try document.snapshot.marks(in: body) == [Mark(1 ..< 2, name: "bold", value: .bool(true))])
        #expect(try document.snapshot.block(at: 0, in: body) == ["type": "paragraph"])
        #expect(try document.snapshot.block(at: 1, in: body) == nil)
        try document.change { edit in
            try edit.update(body, to: [.block(["type": "heading"]), .text("abc")])
        }
        #expect(try document.snapshot.spans(in: body) == [.block(["type": "heading"]), .text("abc")])
    }
}
