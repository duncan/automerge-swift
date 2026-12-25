import Automerge
import Foundation
import XCTest

// Snapshot and SyncState are Sendable, so many threads can use one at once. A Document isn't: each thread
// edits its own. These tests check that no update is lost. Running them under
// ThreadSanitizer (`swift test --sanitize=thread`) also checks the Swift side for data races.
private let threadCount = 8
private let iterationsPerThread = 200

class ConcurrencyTests: XCTestCase {
    struct ConcurrentWorkDidNotFinish: Error {}

    /// Runs `body` on `iterations` threads at once.
    ///
    /// Waits with a timeout, so a locking regression fails the test instead of hanging the test run. On
    /// timeout it throws, so the caller stops before touching shared objects whose lock a stuck worker may
    /// still hold.
    func performConcurrently(
        iterations: Int = threadCount,
        timeout: TimeInterval = 30,
        _ body: @escaping @Sendable (Int) -> Void
    ) throws {
        let finished = XCTestExpectation(description: "concurrent work finished")
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: iterations, execute: body)
            finished.fulfill()
        }
        let result = XCTWaiter.wait(for: [finished], timeout: timeout)
        guard result == .completed else {
            XCTFail("concurrent work did not finish within \(timeout) seconds (\(result))")
            throw ConcurrentWorkDidNotFinish()
        }
    }

    func testMergingADocumentWithItselfChangesNothing() throws {
        let doc = Document()
        try doc.change { try $0.set("title", to: "Hello") }
        let heads = doc.heads
        XCTAssertTrue(try doc.merge(doc.snapshot).isEmpty)
        XCTAssertEqual(try doc.merge(doc.snapshot).patches(), [])
        XCTAssertEqual(doc.heads, heads)
    }

    func testEditsMadeOnManyThreadsAreNotLost() throws {
        let doc = Document()
        let (list, text) = try doc.change { edit in
            try edit.set("count", to: .counter(0))
            return try (edit.makeList("list"), edit.makeText("text"))
        }.result
        let start = doc.snapshot

        let errors = Collector<any Error>()
        let finished = Collector<Snapshot>()
        try performConcurrently { thread in
            do {
                let own = start.fork()
                for i in 0 ..< iterationsPerThread {
                    try own.change { edit in
                        try edit.increment("count")
                        try edit.insert(.scalar(.int(Int64(thread * iterationsPerThread + i))), at: 0, in: list)
                        try edit.insert("x", at: 0, in: text)
                    }
                    guard try own.snapshot.count(of: list) == i + 1 else { return }
                    if i % 50 == 0 {
                        // Every thread reads and saves the one snapshot.
                        _ = start.save()
                        _ = try start.string(of: text)
                        try start.fork().merge(own.snapshot)
                    }
                }
                finished.append(own.snapshot)
            } catch {
                errors.append(error)
            }
        }

        XCTAssertEqual(errors.all.count, 0, "\(errors.all)")
        XCTAssertEqual(finished.all.count, threadCount)
        for snapshot in finished.all { try doc.merge(snapshot) }
        let total = threadCount * iterationsPerThread
        XCTAssertEqual(try doc.snapshot["count"], .scalar(.counter(Int64(total))))
        XCTAssertEqual(try doc.snapshot.string(of: text), String(repeating: "x", count: total))
        XCTAssertEqual(try start.count(of: list), 0, "The snapshot the threads shared hasn't changed")

        // Every inserted value is present exactly once.
        let values = try doc.snapshot.values(in: list)
        XCTAssertEqual(values.count, total)
        XCTAssertEqual(Set(values), Set((0 ..< Int64(total)).map { .scalar(.int($0)) }))

        // The saved document, and one that merges it, have everything in them.
        let reloaded = try Document(doc.snapshot.save())
        XCTAssertEqual(reloaded.heads, doc.heads)
        XCTAssertEqual(try reloaded.snapshot.values(in: list), values)
        let peer = start.fork()
        try peer.merge(doc.snapshot)
        XCTAssertEqual(peer.heads, doc.heads)
        XCTAssertEqual(try peer.snapshot.values(in: list), values)
    }

    func testConcurrentUseOfSharedSyncState() throws {
        let doc = Document()
        for i in 0 ..< 100 {
            try doc.change { try $0.set("key\(i)", to: .int(Int64(i))) }
        }
        let start = doc.snapshot
        let sharedState = SyncState()

        try performConcurrently { _ in
            let own = start.fork()
            for _ in 0 ..< 50 {
                if let message = own.syncMessage(for: sharedState) {
                    _ = try? Document().receiveSyncMessage(message, from: SyncState())
                }
                _ = sharedState.encode()
                _ = sharedState.theirHeads
            }
        }

        // The shared state is still usable for a real sync afterwards.
        sharedState.reset()
        let doc2 = Document()
        sync(doc, sharedState, doc2, SyncState())
        XCTAssertEqual(try doc2.snapshot.keys().count, 100)
    }
}

private final class Collector<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []

    func append(_ value: Value) {
        lock.lock()
        defer { lock.unlock() }
        values.append(value)
    }

    var all: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}
