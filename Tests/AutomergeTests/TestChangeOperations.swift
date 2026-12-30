import Automerge
import Foundation
import XCTest

final class TestChangeOperations: XCTestCase {
    private typealias Action = ChangeOperation.Action
    private typealias Place = ChangeOperation.Place

    /// Makes one change and returns it.
    private func change(_ doc: Document, _ edit: (inout Transaction) throws -> Void) throws -> Change {
        try doc.change { try edit(&$0) }
        return try XCTUnwrap(doc.heads.hashes.first.flatMap(doc.change(with:)))
    }

    private func randomDocument(seed: UInt64) throws -> Document {
        var editor = RandomEditor(seed: seed)
        let doc = Document()
        for _ in 0 ..< 10 {
            try doc.change { edit in
                for _ in 0 ..< 4 { try editor.edit(&edit, as: "doc") }
            }
        }
        return doc
    }

    private func id(_ counter: UInt64, _ doc: Document) -> OperationID {
        OperationID("\(counter)@\(doc.actor)")!
    }

    // MARK: Operations

    func testMapOperations() throws {
        let doc = Document()
        let first = try change(doc) {
            try $0.set("title", to: "One")
            try $0.set("done", to: false)
        }
        let operations = try first.operations()
        XCTAssertEqual(operations.map(\.id), [id(1, doc), id(2, doc)])
        XCTAssertTrue(operations.allSatisfy { $0.object == MapID.root && $0.predecessors.isEmpty })
        XCTAssertEqual(operations.map(\.place), [.key("title"), .key("done")])
        XCTAssertEqual(operations.map(\.action), [.set(.scalar("One")), .set(.scalar(false))])

        let second = try change(doc) {
            try $0.set("title", to: "Two")
            try $0.remove("done")
        }
        XCTAssertEqual(try second.operations().map(\.action), [.set(.scalar("Two")), .delete])
        XCTAssertEqual(try second.operations().map(\.predecessors), [[id(1, doc)], [id(2, doc)]])
    }

    func testANewObjectHasItsOperationsID() throws {
        let doc = Document()
        var made: (map: MapID, list: ListID, text: TextID)?
        let operations = try change(doc) {
            let map = try $0.makeMap("map")
            made = try (map, $0.makeList("list"), $0.makeText("text"))
            try $0.set("inside", to: 1, in: map)
        }.operations()
        let (map, list, text) = try XCTUnwrap(made)
        XCTAssertEqual(operations.map(\.action), [.set(.map(map)), .set(.list(list)), .set(.text(text)), .set(.scalar(1))])
        XCTAssertEqual(operations[0].id.description, map.description)
        XCTAssertTrue(operations[3].object == map)
        XCTAssertEqual(try doc.snapshot.object(operations[3].object), .map(map))
    }

    func testListOperationsNameElementsByTheirInsertion() throws {
        let doc = Document()
        let list = try doc.change { try $0.makeList("list") }.result
        let inserted = try change(doc) {
            try $0.append("a", to: list)
            try $0.append("b", to: list)
        }
        XCTAssertEqual(try inserted.operations().map(\.place), [.insertion(after: nil), .insertion(after: id(2, doc))])

        let replaced = try change(doc) { try $0.set(at: 0, to: "A", in: list) }
        XCTAssertEqual(try replaced.operations().map(\.place), [.element(id(2, doc))])

        // The element's place is still its insertion, but the value to delete is now the replacement.
        let deleted = try change(doc) { try $0.remove(at: 0, from: list) }
        let operation = try XCTUnwrap(deleted.operations().first)
        XCTAssertEqual(operation.place, .element(id(2, doc)))
        XCTAssertEqual(operation.action, .delete)
        XCTAssertEqual(operation.predecessors, [id(4, doc)])
        XCTAssertTrue(operation.object == list)
    }

    func testTextOperationsAreOnePerCharacter() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text", "") }.result
        let operations = try change(doc) { try $0.append("hé", to: text) }.operations()
        XCTAssertEqual(operations.map(\.action), [.set(.scalar("h")), .set(.scalar("é"))])
        XCTAssertEqual(operations.map(\.place), [.insertion(after: nil), .insertion(after: id(2, doc))])
        XCTAssertTrue(operations.allSatisfy { $0.object == text })
    }

    func testMarkOperations() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text", "hello") }.result
        for (expansion, before, after) in [
            (MarkExpansion.none, false, false), (.before, true, false), (.after, false, true), (.both, true, true),
        ] {
            let operations = try change(doc) {
                try $0.mark(0 ..< 5, name: "bold", value: true, expand: expansion, in: text)
            }.operations()
            XCTAssertEqual(
                operations.map(\.action),
                [.beginMark(name: "bold", value: true, expands: before), .endMark(expands: after)]
            )
        }
        let cleared = try change(doc) { try $0.unmark(0 ..< 5, name: "bold", in: text) }.operations()
        guard case .beginMark("bold", .null, _)? = cleared.first?.action else {
            return XCTFail("\(cleared)")
        }
    }

    func testCounterOperations() throws {
        let doc = Document()
        try doc.change { try $0.set("votes", to: .counter(3)) }
        let operations = try change(doc) {
            try $0.increment("votes", by: 2)
            try $0.increment("votes", by: -5)
        }.operations()
        XCTAssertEqual(operations.map(\.action), [.increment(2), .increment(-5)])
        XCTAssertEqual(operations.first?.predecessors, [id(1, doc)])
    }

    func testResolvingAConflictReplacesEveryValue() throws {
        let doc = Document()
        try doc.change { try $0.set("start", to: true) }
        let peer = doc.snapshot.fork()
        try doc.change { try $0.set("shop", to: "Store") }
        try peer.change { try $0.set("shop", to: "Market") }
        try doc.merge(peer.snapshot)
        let candidates = try doc.snapshot.candidates("shop").map(\.id)
        XCTAssertEqual(candidates.count, 2)

        let before = doc.snapshot
        let operation = try change(doc) { try $0.set("shop", to: "Bakery") }.operations().first
        XCTAssertEqual(operation?.action, .set(.scalar("Bakery")))
        XCTAssertEqual(Set(try XCTUnwrap(operation).predecessors), Set(candidates))

        // Choosing the value that already shows keeps it, and deletes the other.
        let chooser = before.fork()
        let shown = try XCTUnwrap(before["shop"]?.scalarValue)
        let winner = try before.candidates("shop").first { $0.value == .scalar(shown) }?.id
        let choice = try change(chooser) { try $0.set("shop", to: .scalar(shown)) }.operations()
        XCTAssertEqual(choice.map(\.action), [.delete])
        XCTAssertEqual(choice.first?.predecessors, candidates.filter { $0 != winner })
    }

    // MARK: Counts

    func testCountsAgreeWithTheMetadataAndTheOperations() throws {
        for seed in 1 ... 10 {
            let doc = try randomDocument(seed: UInt64(seed))
            for metadata in try doc.snapshot.changes() {
                let change = try XCTUnwrap(doc.change(with: metadata.hash))
                XCTAssertEqual(change.sequenceNumber, metadata.sequenceNumber)
                XCTAssertEqual(change.startOp, metadata.startOp)
                XCTAssertEqual(change.maxOp, metadata.maxOp)

                let operations = try change.operations()
                XCTAssertEqual(change.operationCount, operations.count)
                XCTAssertEqual(operations.map(\.id.counter), Array(change.startOp ..< change.maxOp + 1))
                for operation in operations {
                    XCTAssertEqual(doc.snapshot.change(of: operation.id)?.hash, metadata.hash)
                }
            }
        }
    }

    func testAnEmptyChangeHasNoOperations() throws {
        for doc in [Document(), try randomDocument(seed: 1)] {
            doc.addEmptyChange(message: "Nothing")
            let change = try XCTUnwrap(doc.heads.hashes.first.flatMap(doc.change(with:)))
            XCTAssertEqual(change.operationCount, 0)
            XCTAssertEqual(try change.operations(), [])
        }
    }

    // MARK: Batches

    func testABatchGivesTheChangesThatApplyWould() throws {
        let doc = try randomDocument(seed: 2)
        let changes = try doc.snapshot.changes().map { try XCTUnwrap(doc.change(with: $0.hash)) }
        XCTAssertGreaterThan(changes.count, 1)
        XCTAssertEqual(try Change.changes(in: doc.snapshot.encodedChanges()), changes)
        XCTAssertEqual(try Change.changes(in: doc.save()).map(\.hash), changes.map(\.hash))
        XCTAssertEqual(try Change.changes(in: Data()), [])
    }

    func testADamagedBatchThrows() throws {
        let doc = try randomDocument(seed: 3)
        let data = try doc.snapshot.encodedChanges()
        var damaged = data
        damaged[damaged.count / 2] ^= 1
        for bad in [damaged, data.dropLast(), data + Data([0]), Data([1, 2, 3])] {
            XCTAssertThrowsError(try Change.changes(in: bad)) { error in
                guard case .invalidChanges? = error as? AutomergeError else { return XCTFail("\(error)") }
            }
        }
    }

    func testLookingAtABatchShowsWhatADocumentLacks() throws {
        let doc = Document()
        try doc.change { try $0.set("a", to: 1) }
        let peer = doc.snapshot.fork()
        try peer.change { try $0.set("b", to: 2) }
        let waiting = peer.heads
        try peer.change { try $0.set("c", to: 3) }

        let all = try Change.changes(in: peer.snapshot.encodedChanges())
        XCTAssertEqual(all.map { doc.change(with: $0.hash) == nil }, [false, true, true])

        let last = try Change.changes(in: peer.snapshot.encodedChanges(since: waiting))
        XCTAssertEqual(last.map(\.deps), [Array(waiting.hashes)])
    }
}
