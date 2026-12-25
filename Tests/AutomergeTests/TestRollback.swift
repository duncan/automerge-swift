import Automerge
import XCTest

final class RollbackTests: XCTestCase {
    func testRollingBackUndoesOnlyTheTransactionsEdits() throws {
        let doc = Document()
        let text = try doc.change { edit in
            try edit.set("count", to: .counter(1))
            return try edit.makeText("text", "Hello")
        }.result
        let heads = doc.heads

        var transaction = doc.begin()
        try transaction.replace(0 ..< 5, with: "Bye", in: text)
        try transaction.mark(0 ..< 3, name: "bold", value: .bool(true), expand: .both, in: text)
        try transaction.increment("count", by: 4)
        try transaction.set("new", to: 1)
        _ = consume transaction

        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello")
        XCTAssertEqual(try doc.snapshot.marks(in: text), [])
        XCTAssertEqual(try doc.snapshot["count"], .scalar(.counter(1)))
        XCTAssertNil(try doc.snapshot["new"])
        XCTAssertEqual(doc.heads, heads)
    }

    func testAFailedGroupOfEditsIsUndone() throws {
        let doc = Document()
        let list = try doc.change { edit in
            try edit.set("title", to: "Before")
            return try edit.makeList("list")
        }.result
        XCTAssertThrowsError(try doc.change { edit in
            try edit.set("title", to: "After")
            try edit.insert(1, at: 5, in: list)
        })
        XCTAssertEqual(try doc.snapshot["title"], .scalar(.string("Before")))
    }

    /// Rolling back an actor's first edits removes the actor, which moves the others in the core's table.
    func testADocumentStillWorksAfterRollingBackItsActorsFirstEdits() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text", "Hello") }.result

        for byte in [UInt8(0x00), 0xFF] {
            let copy = try Document(doc.snapshot.save(), author: AuthorID(uuid: UUID()))
            let peer = doc.snapshot.fork()
            try peer.setActor(XCTUnwrap(ActorID(data: Data([byte]))))
            for target in [copy, peer] {
                var transaction = target.begin()
                try transaction.remove(0 ..< 5, from: text)
                _ = consume transaction
                XCTAssertEqual(target.heads, doc.heads)
                try target.change { try $0.insert("!", at: 5, in: text) }
                XCTAssertEqual(try target.snapshot.string(of: text), "Hello!")
                XCTAssertEqual(try target.snapshot.patches(from: doc.heads).count, 1)
            }
            try copy.merge(peer.snapshot)
            let reloaded = try Document(copy.snapshot.save())
            XCTAssertEqual(try reloaded.snapshot.string(of: text), "Hello!!")
            XCTAssertEqual(reloaded.heads, copy.heads)
        }
    }
}
