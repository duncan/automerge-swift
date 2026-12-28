import Automerge
import Foundation
import XCTest

final class TestApplyDamagedChanges: XCTestCase {
    /// A document's first version, and three changes that each set `count`.
    private func makeChanges() throws -> (start: Snapshot, changes: [Data]) {
        let doc = Document()
        try doc.change { try $0.set("count", to: 0) }
        let start = doc.snapshot
        let changes = try (1 ... 3).map { count in
            let before = doc.heads
            try doc.change { try $0.set("count", to: .int(Int64(count))) }
            return try doc.snapshot.encodedChanges(since: before)
        }
        return (start, changes)
    }

    /// Batches with something wrong, and how many of the three changes come before it.
    private func damagedBatches(_ changes: [Data]) -> [(name: String, data: Data, good: Int)] {
        var damaged = [UInt8](changes[1])
        damaged[damaged.count - 1] ^= 1
        var badChecksum = [UInt8](changes[1])
        badChecksum[4] ^= 1
        return [
            ("junk", Data([1, 2, 3, 4, 5]), 0),
            ("only a damaged change", Data(damaged), 0),
            ("damaged in the middle", changes[0] + Data(damaged) + changes[2], 1),
            ("wrong checksum in the middle", changes[0] + Data(badChecksum) + changes[2], 1),
            ("junk between changes", changes[0] + Data([1, 2, 3]) + changes[1], 1),
            ("cut short", changes[0] + changes[1].dropLast(), 1),
            ("junk at the end", changes.reduce(Data(), +) + Data([0]), 3),
        ]
    }

    func testDamagedChangesLeaveTheDocumentAsItWas() throws {
        let (start, changes) = try makeChanges()
        for (name, data, _) in damagedBatches(changes) {
            for doc in [start.fork(), Document()] {
                let (heads, saved) = (doc.heads, doc.save())
                XCTAssertThrowsError(try doc.apply(data), name) { error in
                    guard case .invalidChanges? = error as? AutomergeError else { return XCTFail("\(name): \(error)") }
                }
                XCTAssertEqual(doc.heads, heads, name)
                XCTAssertEqual(doc.save(), saved, "\(name): nothing is left waiting either")
            }
        }
    }

    func testTheSameChangesApplyAfterADamagedCopy() throws {
        let (start, changes) = try makeChanges()
        let doc = start.fork()
        XCTAssertThrowsError(try doc.apply(damagedBatches(changes)[2].data))
        XCTAssertFalse(try doc.apply(changes.reduce(Data(), +)).isEmpty)
        XCTAssertEqual(try doc.snapshot["count"], .scalar(.int(3)))
    }

    func testRecoveringTheChangesBeforeTheDamage() throws {
        let (start, changes) = try makeChanges()
        for (name, data, good) in damagedBatches(changes) {
            let doc = start.fork()
            let (event, damage) = try doc.applyChangesBeforeDamage(data)
            guard case .invalidChanges? = damage else { return XCTFail("\(name): \(String(describing: damage))") }
            XCTAssertEqual(event.isEmpty, good == 0, name)
            XCTAssertEqual(try doc.snapshot["count"], .scalar(.int(Int64(good))), name)
        }
    }

    func testRecoveringIntoAnEmptyDocumentKeepsEveryChangeBeforeTheDamage() throws {
        let (start, changes) = try makeChanges()
        let doc = Document()
        let damage = try doc.applyChangesBeforeDamage(start.save() + changes[0] + changes[1].dropLast()).damage
        XCTAssertNotNil(damage)
        XCTAssertEqual(try doc.snapshot["count"], .scalar(.int(1)))
    }

    func testRecoveringGoodChangesReportsNoDamage() throws {
        let (start, changes) = try makeChanges()
        let doc = start.fork()
        XCTAssertNil(try doc.applyChangesBeforeDamage(changes.reduce(Data(), +)).damage)
        XCTAssertEqual(try doc.snapshot["count"], .scalar(.int(3)))
        XCTAssertNil(try doc.applyChangesBeforeDamage(Data()).damage)
    }

    func testAChangeWithAWrongChecksumDoesNotDecode() throws {
        var bytes = try [UInt8](makeChanges().changes[0])
        XCTAssertNoThrow(try Change(bytes: Data(bytes)))
        bytes[4] ^= 1
        XCTAssertThrowsError(try Change(bytes: Data(bytes))) { error in
            guard case .invalidChanges? = error as? AutomergeError else { return XCTFail("\(error)") }
        }
    }
}
