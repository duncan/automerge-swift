@testable import Automerge
import Foundation
import XCTest

/// When the Rust library panics during a throwing call, UniFFI reports it with its own error type,
/// which isn't public. These check that such an error reaches callers as `AutomergeError`, and that the document is still good.
class UnexpectedFailureTests: XCTestCase {
    struct StandIn: Error, CustomStringConvertible {
        var description: String { "rustPanic(\"simulated\")" }
    }

    func testAnUnexpectedFailureThrowsAnAutomergeErrorThatSaysSo() {
        XCTAssertThrowsError(try engine { () throws -> Void in throw StandIn() }) { error in
            guard case let .unexpected(message)? = error as? AutomergeError else {
                return XCTFail("expected AutomergeError.unexpected, got \(error)")
            }
            XCTAssertTrue(message.contains("rustPanic(\"simulated\")"), message)
            XCTAssertTrue(error.localizedDescription.contains("unexpectedly"), error.localizedDescription)
        }
    }

    /// Two changes that together add more to a counter than an `Int64` holds. A Rust library with overflow checks, as in
    /// debug builds, panics when it adds them up. Without the checks, nothing here fails.
    private func overflowing() throws -> (source: Document, before: Heads) {
        let source = Document()
        try source.change { try $0.set("votes", to: .counter(-Int64.max)) }
        let before = source.heads
        for _ in 0 ..< 2 { try source.change { try $0.increment("votes", by: .max) } }
        return (source, before)
    }

    func testAPanicWhileReceivingChangesLeavesTheDocumentAsItWas() throws {
        let (source, before) = try overflowing()
        let original = try source.snapshot(at: before)
        let receivers: [(Document) throws -> Void] = [
            { try $0.apply(source.snapshot.encodedChanges(since: before)) },
            { try $0.merge(source.snapshot) },
            { document in
                // A failed exchange has to start again with new states on both sides.
                let (mine, peer) = (SyncState(), SyncState())
                for _ in 0 ..< 20 {
                    let message = source.syncMessage(for: peer), answer = document.syncMessage(for: mine)
                    if message == nil, answer == nil { return }
                    if let answer { try source.receiveSyncMessage(answer, from: peer) }
                    if let message { try document.receiveSyncMessage(message, from: mine) }
                }
                XCTFail("The documents never finished syncing")
            },
        ]
        for receive in receivers {
            let document = original.fork()
            do {
                try receive(document)
                XCTAssertEqual(document.heads, source.heads)
                XCTAssertEqual(try document.snapshot["votes"]?.counterValue, .max)
            } catch {
                guard case .unexpected? = error as? AutomergeError else { return XCTFail("\(error)") }
                XCTAssertEqual(document.heads, before)
                XCTAssertThrowsError(try receive(document), "It isn't half applied, so it fails again")
            }
            try document.change { try $0.set("more", to: true) }
            XCTAssertEqual(try document.snapshot.changes().count, try Document(document.save()).snapshot.changes().count)
            XCTAssertEqual(try Document(document.save()).snapshot["more"]?.boolValue, true)
        }
    }

    func testAPanicWhileComparingVersionsThrows() throws {
        let (source, before) = try overflowing()
        let copy = try source.snapshot(at: before).fork()
        do {
            _ = try source.snapshot.patches(from: before)
        } catch {
            guard case .unexpected = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try source.snapshot["votes"]?.counterValue, .max)
        let event = try copy.change { try $0.set("a", to: 1) }.event
        XCTAssertEqual(try event.patches().count, 1)
    }

    func testKnownErrorsKeepTheirOwnCases() throws {
        let doc = Document()
        XCTAssertThrowsError(try Document(Data([0x00]))) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
        XCTAssertThrowsError(try SyncState(bytes: Data([0x00]))) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
        XCTAssertThrowsError(try doc.receiveSyncMessage(Data([0x42, 0x00]), from: SyncState())) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
    }
}
