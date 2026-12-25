import Automerge
import XCTest

/// The object graphs most likely to form reference cycles: documents and their forks, and
/// observers. Each object must be freed once the test lets go of it.
final class MemoryLeakTests: XCTestCase {
    func testDocumentsAndForksAreFreed() throws {
        let doc = Document()
        try doc.change { try $0.set("key", to: .string("value")) }
        let fork = doc.snapshot.fork()
        try fork.change { try $0.set("other", to: .int(1)) }
        try doc.merge(fork.snapshot)
        let historical = try doc.snapshot(at: fork.heads).fork()
        let reloaded = try Document(doc.snapshot.save())
        for instance in [doc, fork, historical, reloaded] {
            trackForMemoryLeak(instance: instance)
        }
    }

    func testSyncedDocumentsAreFreed() throws {
        let doc1 = Document()
        let doc2 = Document()
        try doc1.change { try $0.set("key", to: .string("value")) }
        let (state1, state2) = (SyncState(), SyncState())
        while let message = doc1.syncMessage(for: state1) {
            try doc2.receiveSyncMessage(message, from: state2)
            guard let reply = doc2.syncMessage(for: state2) else { break }
            try doc1.receiveSyncMessage(reply, from: state1)
        }
        trackForMemoryLeak(instance: doc1)
        trackForMemoryLeak(instance: doc2)
    }

    func testAnObservedDocumentIsFreed() async throws {
        weak var freed: Document?
        var changes: AsyncStream<DocumentChange>?
        do {
            let doc = Document()
            freed = doc
            changes = doc.changes()
            try doc.change { try $0.set("key", to: .string("value")) }
        }
        XCTAssertNil(freed, "An observer doesn't keep the document")
        var count = 0
        for await _ in try XCTUnwrap(changes) { count += 1 }
        XCTAssertEqual(count, 1)
    }

    func testAChangeAndASnapshotDontKeepTheDocument() throws {
        weak var freed: Document?
        var kept: (Snapshot, DocumentChange)?
        do {
            let doc = Document()
            freed = doc
            let change = try doc.change { try $0.set("key", to: .string("value")) }.change
            kept = (doc.snapshot, change)
        }
        XCTAssertNil(freed)
        XCTAssertEqual(try kept?.0["key"], .scalar(.string("value")))
        XCTAssertEqual(kept?.1.patches().count, 1)
    }
}
