@testable import Automerge
import XCTest

final class RollbackTests: XCTestCase {
    func testRollbackUndoesOnlyUncommittedEdits() throws {
        let doc = Document()
        let text = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: "Hello")
        try doc.put(obj: ObjId.ROOT, key: "count", value: .Counter(1))
        doc.commitWith()
        let heads = doc.heads()

        try doc.spliceText(obj: text, start: 0, delete: 5, value: "Bye")
        try doc.mark(obj: text, start: 0, end: 3, expand: .both, name: "bold", value: .Boolean(true))
        try doc.increment(obj: ObjId.ROOT, key: "count", by: 4)
        try doc.put(obj: ObjId.ROOT, key: "new", value: .Int(1))
        XCTAssertGreaterThan(doc.rollback(), 0)

        XCTAssertEqual(try doc.text(obj: text), "Hello")
        XCTAssertEqual(try doc.marks(obj: text), [])
        XCTAssertEqual(try doc.get(obj: ObjId.ROOT, key: "count"), .Scalar(.Counter(1)))
        XCTAssertNil(try doc.get(obj: ObjId.ROOT, key: "new"))
        XCTAssertEqual(doc.heads(), heads)
        XCTAssertEqual(doc.rollback(), 0, "Nothing is left to undo")
    }

    func testAFailedGroupOfEditsCanBeUndone() throws {
        let doc = Document()
        try doc.put(obj: ObjId.ROOT, key: "title", value: .String("Before"))
        doc.commitWith()
        XCTAssertThrowsError(try {
            try doc.put(obj: ObjId.ROOT, key: "title", value: .String("After"))
            try doc.insert(obj: ObjId.ROOT, index: 0, value: .Int(1))
        }())
        XCTAssertEqual(try doc.get(obj: ObjId.ROOT, key: "title"), .Scalar(.String("After")))
        XCTAssertEqual(doc.rollback(), 1, "Only the first edit made an operation")
        XCTAssertEqual(try doc.get(obj: ObjId.ROOT, key: "title"), .Scalar(.String("Before")))
    }

    /// Rolling back an actor's first edits removes the actor, which moves the others in the core's table.
    func testADocumentStillWorksAfterRollingBackItsActorsFirstEdits() throws {
        let doc = Document()
        let text = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: "Hello")
        doc.commitWith()

        for byte in [UInt8(0x00), 0xFF] {
            let copy = try Document(doc.save(), author: AuthorId(uuid: UUID()))
            let peer = doc.fork()
            peer.actor = try XCTUnwrap(ActorId(data: Data([byte])))
            for target in [copy, peer] {
                try target.spliceText(obj: text, start: 0, delete: 5)
                target.rollback()
                XCTAssertEqual(target.heads(), doc.heads())
                try target.spliceText(obj: text, start: 5, delete: 0, value: "!")
                XCTAssertEqual(try target.text(obj: text), "Hello!")
                XCTAssertEqual(target.difference(from: doc.heads(), to: target.heads()).count, 1)
            }
            try copy.merge(other: peer)
            let reloaded = try Document(copy.save())
            XCTAssertEqual(try reloaded.text(obj: text), "Hello!!")
            XCTAssertEqual(reloaded.heads(), copy.heads())
        }
    }

    #if canImport(Combine)
    func testRollbackTellsObservers() throws {
        let doc = Document()
        try doc.put(obj: ObjId.ROOT, key: "a", value: .Int(1))
        var changes = 0
        let will = doc.objectWillChange.sink { changes += 1 }
        let did = doc.objectDidChange.sink { changes += 1 }
        doc.rollback()
        XCTAssertEqual(changes, 2)
        withExtendedLifetime((will, did)) {}
    }
    #endif
}
