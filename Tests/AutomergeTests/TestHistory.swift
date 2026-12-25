import Automerge
import XCTest

class HistoryTests: XCTestCase {
    func testHeadsDuringChanges() throws {
        let doc = Document()
        try doc.change { try $0.set("key", to: .string("one")) }
        XCTAssertEqual(doc.heads.hashes.count, 1)

        try doc.change { try $0.set("key", to: .string("two")) }
        XCTAssertEqual(doc.heads.hashes.count, 1)

        let replicaDoc = doc.snapshot.fork()
        XCTAssertEqual(doc.heads.hashes.count, 1)
        XCTAssertEqual(replicaDoc.heads.hashes.count, 1)
        XCTAssertEqual(doc.heads, replicaDoc.heads)

        try doc.change { try $0.set("newkey", to: .string("beta")) }
        try replicaDoc.change { try $0.set("newkey", to: .string("alpha")) }
        XCTAssertEqual(doc.heads.hashes.count, 1)
        XCTAssertEqual(replicaDoc.heads.hashes.count, 1)
        XCTAssertNotEqual(doc.heads, replicaDoc.heads)

        // The number of ChangeHash values returned from heads() is the
        // number of concurrent changes to the document that it's aware of.

        // In a linear document, the number of heads is 1.
        try doc.merge(replicaDoc.snapshot)
        XCTAssertEqual(doc.heads.hashes.count, 2)
        XCTAssertEqual(replicaDoc.heads.hashes.count, 1)
        XCTAssertNotEqual(doc.heads, replicaDoc.heads)
    }

    func testChangeCountsInHeadsAndChanges() throws {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("one")) }
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash).count, 1)

        try! doc.change { try $0.set("key", to: .string("two")) }
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash).count, 2)

        let replicaDoc = doc.snapshot.fork()
        XCTAssertEqual(doc.heads, replicaDoc.heads)
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash), try replicaDoc.snapshot.changes().map(\.hash))

        try! doc.change { try $0.set("key", to: .string("three")) }
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash).count, 3)
        XCTAssertEqual(try replicaDoc.snapshot.changes().map(\.hash).count, 2)

        try doc.change { try $0.set("newkey", to: .string("beta")) }
        try replicaDoc.change { try $0.set("newkey", to: .string("alpha")) }
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash).count, 4)
        XCTAssertEqual(try replicaDoc.snapshot.changes().map(\.hash).count, 3)

        try doc.merge(replicaDoc.snapshot)
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash).count, 5)
        XCTAssertEqual(try replicaDoc.snapshot.changes().map(\.hash).count, 3)
    }
}
