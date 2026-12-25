import Automerge
import Foundation
import Testing

/// How concurrent changes resolve when replicas merge. Each test makes the same kind of concurrent
/// change on two replicas, merges them in both directions, and checks that both directions agree on
/// the expected result.
@Suite("Merge semantics")
struct MergeSemanticsTests {
    /// A document with a list at `list` and text at `text`, and two forks of it with fixed actors, so
    /// that which actor wins a conflict is deterministic. Actor `b` sorts after actor `a`.
    struct Replicas {
        let a: Document
        let b: Document
        let list: ListID
        let text: TextID

        init(setUp: (Document, ListID, TextID) throws -> Void = { _, _, _ in }) throws {
            let base = Document()
            try base.setActor(actor(0x00))
            list = try base.change { try $0.makeList("list") }.result
            text = try base.change { try $0.makeText("text") }.result
            try setUp(base, list, text)
            a = base.snapshot.fork()
            try a.setActor(actor(0x0A))
            b = base.snapshot.fork()
            try b.setActor(actor(0x0B))
        }

        /// Merges the replicas in both directions, checks that the results agree, and returns one.
        func merged(sourceLocation: SourceLocation = #_sourceLocation) throws -> Document {
            let ab = a.snapshot.fork()
            try ab.merge(b.snapshot)
            let ba = b.snapshot.fork()
            try ba.merge(a.snapshot)
            #expect(ab.heads == ba.heads, sourceLocation: sourceLocation)
            #expect(
                try CorpusDump.contents(of: ab.snapshot) == CorpusDump.contents(of: ba.snapshot),
                "merging in either direction should give the same document",
                sourceLocation: sourceLocation
            )
            return ab
        }
    }

    // MARK: Maps

    @Test("Concurrent puts to one key conflict, and the higher actor wins")
    func concurrentPutsConflict() throws {
        let replicas = try Replicas()
        try replicas.a.change { try $0.set("key", to: .string("from a")) }
        try replicas.b.change { try $0.set("key", to: .int(2)) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot["key"] == .scalar(.int(2)))
        #expect(try Set(doc.snapshot.candidates("key").map(\.value)) == [.scalar(.string("from a")), .scalar(.int(2))])
    }

    @Test("A later put resolves a conflict")
    func laterPutResolvesConflict() throws {
        let replicas = try Replicas()
        try replicas.a.change { try $0.set("key", to: .string("from a")) }
        try replicas.b.change { try $0.set("key", to: .string("from b")) }
        let doc = try replicas.merged()

        try doc.change { try $0.set("key", to: .string("resolved")) }
        #expect(try Set(doc.snapshot.candidates("key").map(\.value)) == [.scalar(.string("resolved"))])
    }

    @Test("A put concurrent with a delete survives")
    func putSurvivesConcurrentDelete() throws {
        let replicas = try Replicas { base, _, _ in
            try base.change { try $0.set("key", to: .string("original")) }
        }
        try replicas.a.change { try $0.remove("key") }
        try replicas.b.change { try $0.set("key", to: .string("updated")) }

        let doc = try replicas.merged()
        #expect(try Set(doc.snapshot.candidates("key").map(\.value)) == [.scalar(.string("updated"))])
    }

    @Test("Concurrent deletes of one key delete it once")
    func concurrentDeletes() throws {
        let replicas = try Replicas { base, _, _ in
            try base.change { try $0.set("key", to: .string("original")) }
            try base.change { try $0.set("other", to: .string("kept")) }
        }
        try replicas.a.change { try $0.remove("key") }
        try replicas.b.change { try $0.remove("key") }

        let doc = try replicas.merged()
        #expect(try doc.snapshot["key"] == nil)
        #expect(try doc.snapshot.keys() == ["list", "other", "text"])
    }

    @Test("Edits inside a map concurrent with deleting it are lost")
    func editsInsideDeletedMapAreLost() throws {
        var map = MapID.root
        let replicas = try Replicas { base, _, _ in
            map = try base.change { try $0.makeMap("map") }.result
            try base.change { try $0.set("value", to: .int(1), in: map) }
        }
        try replicas.a.change { try $0.remove("map") }
        try replicas.b.change { try $0.set("value", to: .int(2), in: map) }
        try replicas.b.change { try $0.set("added", to: .int(3), in: map) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot["map"] == nil)
    }

    @Test("Concurrently created objects at one key conflict, and each keeps its own contents")
    func concurrentObjectsConflict() throws {
        let replicas = try Replicas()
        let mapA = try replicas.a.change { try $0.makeMap("key") }.result
        try replicas.a.change { try $0.set("from", to: .string("a"), in: mapA) }
        let mapB = try replicas.b.change { try $0.makeMap("key") }.result
        try replicas.b.change { try $0.set("from", to: .string("b"), in: mapB) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot["key"] == .map(mapB))
        #expect(try Set(doc.snapshot.candidates("key").map(\.value)) == [.map(mapA), .map(mapB)])
        #expect(try doc.snapshot["from", in: mapA] == .scalar(.string("a")))
        #expect(try doc.snapshot["from", in: mapB] == .scalar(.string("b")))
    }

    // MARK: Counters

    @Test("Concurrent increments add up")
    func concurrentIncrementsAddUp() throws {
        let replicas = try Replicas { base, _, _ in
            try base.change { try $0.set("count", to: .counter(10)) }
        }
        try replicas.a.change { try $0.increment("count", by: 3) }
        try replicas.a.change { try $0.increment("count", by: 2) }
        try replicas.b.change { try $0.increment("count", by: -4) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot["count"] == .scalar(.counter(11)))
    }

    @Test("Setting a counter overwrites concurrent increments")
    func putOverwritesConcurrentIncrement() throws {
        let replicas = try Replicas { base, _, _ in
            try base.change { try $0.set("count", to: .counter(10)) }
        }
        try replicas.a.change { try $0.increment("count", by: 5) }
        try replicas.b.change { try $0.set("count", to: .counter(0)) }

        let doc = try replicas.merged()
        // An increment isn't a new value, so it doesn't conflict with the put: it applies to the
        // counter the put replaced.
        let values = try Set(doc.snapshot.candidates("count").map(\.value))
        #expect(values == [.scalar(.counter(0))])
    }

    // MARK: Lists

    @Test("Concurrent inserts at one index both survive, in the same order on both replicas")
    func concurrentInsertsAtOneIndex() throws {
        let replicas = try Replicas { base, list, _ in
            try base.change { try $0.insert(.string("first"), at: 0, in: list) }
            try base.change { try $0.insert(.string("last"), at: 1, in: list) }
        }
        try replicas.a.change { try $0.insert(.string("a"), at: 1, in: replicas.list) }
        try replicas.b.change { try $0.insert(.string("b"), at: 1, in: replicas.list) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.values(in: replicas.list) == ["first", "b", "a", "last"].map { .scalar(.string($0)) })
    }

    @Test("Concurrent deletes of one list element delete only that element")
    func concurrentListDeletes() throws {
        let replicas = try Replicas { base, list, _ in
            for (index, value) in ["x", "y", "z"].enumerated() {
                try base.change { try $0.insert(.string(value), at: index, in: list) }
            }
        }
        try replicas.a.change { try $0.remove(at: 1, from: replicas.list) }
        try replicas.b.change { try $0.remove(at: 1, from: replicas.list) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.values(in: replicas.list) == [.scalar(.string("x")), .scalar(.string("z"))])
    }

    @Test("Setting a list element concurrently with deleting it keeps the element")
    func putSurvivesConcurrentListDelete() throws {
        let replicas = try Replicas { base, list, _ in
            try base.change { try $0.insert(.string("original"), at: 0, in: list) }
        }
        try replicas.a.change { try $0.remove(at: 0, from: replicas.list) }
        try replicas.b.change { try $0.set(at: 0, to: .string("updated"), in: replicas.list) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.values(in: replicas.list) == [.scalar(.string("updated"))])
    }

    @Test("Inserts next to a concurrently deleted element keep their place")
    func insertNextToDeletedElement() throws {
        let replicas = try Replicas { base, list, _ in
            for (index, value) in ["x", "y", "z"].enumerated() {
                try base.change { try $0.insert(.string(value), at: index, in: list) }
            }
        }
        try replicas.a.change { try $0.remove(at: 1, from: replicas.list) }
        try replicas.b.change { try $0.insert(.string("after y"), at: 2, in: replicas.list) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.values(in: replicas.list) == ["x", "after y", "z"].map { .scalar(.string($0)) })
    }

    // MARK: Text

    @Test("Words typed concurrently at one position don't interleave")
    func concurrentTypingDoesNotInterleave() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("[]", at: 0, in: text) }
        }
        // Each replica types its word one character at a time, as an editor would.
        for (doc, word) in [(replicas.a, "alpha"), (replicas.b, "beta")] {
            for (offset, character) in word.enumerated() {
                try doc.change { try $0.insert(String(character), at: 1 + offset, in: replicas.text) }
            }
        }

        let doc = try replicas.merged()
        let merged = try doc.snapshot.string(of: replicas.text)
        #expect(merged == "[betaalpha]" || merged == "[alphabeta]")
    }

    @Test("Overlapping concurrent deletes remove each character once")
    func overlappingTextDeletes() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("0123456789", at: 0, in: text) }
        }
        try replicas.a.change { try $0.remove(2..<6, from: replicas.text) } // removes 2345
        try replicas.b.change { try $0.remove(4..<8, from: replicas.text) } // removes 4567

        let doc = try replicas.merged()
        #expect(try doc.snapshot.string(of: replicas.text) == "0189")
    }

    @Test("Text inserted inside a concurrently deleted range survives")
    func insertInsideDeletedRange() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("keep [remove] keep", at: 0, in: text) }
        }
        try replicas.a.change { try $0.remove(5..<13, from: replicas.text) }
        try replicas.b.change { try $0.insert("NEW", at: 8, in: replicas.text) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.string(of: replicas.text) == "keep NEW keep")
    }

    @Test("Concurrent marks on overlapping ranges both apply")
    func concurrentMarks() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("0123456789", at: 0, in: text) }
        }
        try replicas.a.change { try $0.mark(0..<6, name: "bold", value: .bool(true), expand: .none, in: replicas.text) }
        try replicas.b.change { try $0.mark(4..<10, name: "italic", value: .bool(true), expand: .none, in: replicas.text) }

        let doc = try replicas.merged()
        #expect(try doc.snapshot.marks(in: replicas.text) == [
            Mark(0..<6, name: "bold", value: .bool(true)),
            Mark(4..<10, name: "italic", value: .bool(true)),
        ])
    }

    @Test("Concurrently setting and clearing one mark on overlapping ranges resolves the same everywhere")
    func concurrentMarkAndUnmark() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("0123456789", at: 0, in: text) }
            try base.change { try $0.mark(0..<10, name: "bold", value: .bool(true), expand: .none, in: text) }
        }
        try replicas.a.change { try $0.mark(2..<5, name: "bold", value: .null, expand: .none, in: replicas.text) }
        try replicas.b.change { try $0.mark(4..<8, name: "bold", value: .string("heavy"), expand: .none, in: replicas.text) }

        let doc = try replicas.merged()
        // Where the ranges overlap (4..<5) the later op wins, which is b's, since actor b sorts after a.
        #expect(try doc.snapshot.marks(in: replicas.text) == [
            Mark(0..<2, name: "bold", value: .bool(true)),
            Mark(4..<8, name: "bold", value: .string("heavy")),
            Mark(8..<10, name: "bold", value: .bool(true)),
        ])
    }

    @Test("A cursor follows its character through concurrent edits")
    func cursorFollowsConcurrentEdits() throws {
        let replicas = try Replicas { base, _, text in
            try base.change { try $0.insert("hello world", at: 0, in: text) }
        }
        let cursor = try replicas.a.snapshot.cursor(at: 6, in: replicas.text) // "w"
        try replicas.a.change { try $0.insert(">> ", at: 0, in: replicas.text) }
        try replicas.b.change { try $0.insert(",", at: 5, in: replicas.text) }
        try replicas.b.change { try $0.insert("!", at: 12, in: replicas.text) }

        let doc = try replicas.merged()
        let text = try doc.snapshot.string(of: replicas.text)
        let position = try doc.snapshot.position(of: cursor, in: replicas.text)
        #expect(text == ">> hello, world!")
        #expect(position == 10)
    }
}

private func actor(_ byte: UInt8) -> ActorID {
    ActorID(data: Data(repeating: byte, count: 16))!
}
