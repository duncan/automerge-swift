import Automerge
import CoreTransferable
import Foundation
import Testing

@Test func rollbackUndoesEveryEdit() throws {
    let document = Document()
    try document.change { try $0.set("a", to: 1) }
    let heads = document.heads
    var transaction = document.begin()
    try transaction.set("a", to: 2)
    try transaction.set("b", to: 3)
    transaction.rollback()
    #expect(document.heads == heads)
    #expect(try document.snapshot.contents() == ["a": 1])
    // The document can be edited again.
    try document.change { try $0.set("a", to: 4) }
    #expect(try document.snapshot["a"] == .scalar(.int(4)))
}

@Test func marksAtOnePosition() throws {
    let document = Document()
    let text = try document.change { edit in
        let text = try edit.makeText("text", "Hello world")
        try edit.mark(0 ..< 5, name: "bold", value: .bool(true), in: text)
        try edit.mark(3 ..< 8, name: "link", value: .string("x"), in: text)
        #expect(try edit.marks(at: 3, in: text) == ["bold": .bool(true), "link": .string("x")])
        return text
    }.result
    let before = document.snapshot
    try document.change { try $0.unmark(0 ..< 5, name: "bold", in: text) }
    #expect(try before.marks(at: 0, in: text) == ["bold": .bool(true)])
    #expect(try before.marks(at: 4, in: text) == ["bold": .bool(true), "link": .string("x")])
    #expect(try before.marks(at: 7, in: text) == ["link": .string("x")])
    #expect(try before.marks(at: 8, in: text).isEmpty)
    #expect(try document.snapshot.marks(at: 4, in: text) == ["link": .string("x")])
    #expect(throws: AutomergeError.indexOutOfRange) { try before.marks(at: 11, in: text) }
}

@Test func snapshotsAreTransferable() async throws {
    guard #available(macOS 15.2, iOS 18.2, visionOS 2.2, *) else { return }
    let document = Document()
    try document.change { try $0.set("title", to: "Hello") }
    let imported = try await Snapshot(importing: document.snapshot.save(), contentType: .automerge)
    #expect(try imported["title"] == .scalar(.string("Hello")))
    await #expect(throws: (any Error).self) {
        try await Snapshot(importing: Data("not a document".utf8), contentType: .automerge)
    }
}
