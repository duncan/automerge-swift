import Automerge
import Foundation
import Testing

/// `update(_:to:)` for maps and lists, with values that each seed fully determines.
@Suite struct UpdatingValuesTests {
    @Test(arguments: 1 ... 40 as ClosedRange<UInt64>)
    func anyValueReplacesAnyOther(seed: UInt64) throws {
        var random = SeededGenerator(seed: seed)
        let document = Document()
        let (map, list) = try document.change { try ($0.makeMap("map"), $0.makeList("list")) }.result
        for _ in 0 ..< 8 {
            let (fields, values) = (random.fields(depth: 3), random.values(depth: 3))
            let change = try document.change { edit in
                try edit.update(map, to: fields)
                try edit.update(list, to: values)
                // An edit sees its own result.
                #expect(try edit.contents(of: map) == fields)
            }.event
            for snapshot in [change.snapshot, try Document(document.save()).snapshot] {
                #expect(try snapshot.contents(of: map) == fields)
                #expect(try snapshot.contents(of: list) == values)
            }
            // The objects are updated and not replaced.
            #expect(try document.snapshot["map"] == .map(map))
            #expect(try document.snapshot["list"] == .list(list))

            let again = try document.change { edit in
                try edit.update(map, to: fields)
                try edit.update(list, to: values)
            }.event
            #expect(again.isEmpty)
        }
    }

    @Test(arguments: 1 ... 40 as ClosedRange<UInt64>)
    func updatesToDifferentKeysBothSurvive(seed: UInt64) throws {
        var random = SeededGenerator(seed: seed)
        let document = Document()
        let start = random.fields(depth: 2)
        try document.change { try $0.update(.root, to: ["mine": .map(start), "theirs": .map(start)]) }
        let peer = document.snapshot.fork()
        let (mine, theirs) = (random.fields(depth: 3), random.fields(depth: 3))
        try document.change { try $0.update(.root, to: ["mine": .map(mine), "theirs": .map(start)]) }
        try peer.change { try $0.update(.root, to: ["mine": .map(start), "theirs": .map(theirs)]) }
        try expectMerged(document, peer, ["mine": .map(mine), "theirs": .map(theirs)])
    }

    /// Two people rewrite the whole list. One edits a field, adds records and removes some. The other edits another
    /// field of the records that are left.
    @Test(arguments: 1 ... 40 as ClosedRange<UInt64>)
    func recordsWithIDsKeepBothPeoplesEdits(seed: UInt64) throws {
        var random = SeededGenerator(seed: seed)
        let ids = Array(0 ..< 2 + random.below(8))
        let old = ids.map { Record(id: $0) }
        let document = Document()
        let list = try document.change { try $0.makeList("list", old.map(\.value)) }.result
        let peer = document.snapshot.fork()

        var mine = old.filter { _ in !random.chance(25) }
        for index in mine.indices where random.chance(50) { mine[index].name = "Mine \(index)" }
        for id in 100 ..< 100 + random.below(4) {
            mine.insert(Record(id: id, name: "New"), at: random.below(mine.count + 1))
        }
        var theirs = old
        for index in theirs.indices where random.chance(50) {
            guard mine.contains(where: { $0.id == index }) else { continue }
            theirs[index].count = random.below(100)
            theirs[index].body = "Hello there"
        }
        try document.change { try $0.update(list, to: mine.map(\.value)) }
        try peer.change { try $0.update(list, to: theirs.map(\.value)) }

        let expected = mine.map { record in
            var record = record
            if let other = theirs.first(where: { $0.id == record.id }) {
                (record.count, record.body) = (other.count, other.body)
            }
            return record.value
        }
        try expectMerged(document, peer, ["list": .list(expected)])
    }

    @Test func textInsideAValueMerges() throws {
        let document = Document()
        try document.change { try $0.update(.root, to: ["notes": [["id": 1, "body": .text("Hello world")]]]) }
        let peer = document.snapshot.fork()
        try document.change { try $0.update(.root, to: ["notes": [["id": 1, "body": .text("Oh, Hello world")]]]) }
        try peer.change { try $0.update(.root, to: ["notes": [["id": 1, "body": .text("Hello big world")]]]) }
        try expectMerged(document, peer, ["notes": [["id": 1, "body": .text("Oh, Hello big world")]]])
    }

    private func expectMerged(
        _ left: Document, _ right: Document, _ expected: [String: AutomergeValue],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let (leftFirst, rightFirst) = (left.snapshot.fork(), right.snapshot.fork())
        try leftFirst.merge(right.snapshot)
        try rightFirst.merge(left.snapshot)
        for document in [leftFirst, rightFirst] {
            #expect(try document.snapshot.contents() == expected, sourceLocation: sourceLocation)
        }
    }
}

private struct Record {
    var id: Int
    var name = "Item"
    var count = -1
    var body = "Hello"

    var value: AutomergeValue {
        ["id": .int(Int64(id)), "name": .string(name), "count": .int(Int64(count)), "body": .text(body)]
    }
}

extension SeededGenerator {
    fileprivate mutating func fields(depth: Int) -> [String: AutomergeValue] {
        var fields: [String: AutomergeValue] = [:]
        // Few names, so that most of them are in both the old and the new value.
        for _ in 0 ..< below(6) { fields[pick(["a", "b", "c", "id", "", "é 👍🏽"])] = value(depth: depth - 1) }
        return fields
    }

    fileprivate mutating func values(depth: Int) -> [AutomergeValue] {
        (0 ..< below(7)).map { _ in value(depth: depth - 1) }
    }

    private mutating func value(depth: Int) -> AutomergeValue {
        switch below(depth > 0 ? 12 : 9) {
        case 0: .null
        case 1: .bool(chance(50))
        case 2: .int(Int64(below(3)))
        case 3: .uint(UInt64(below(3)))
        case 4: .double(pick([0.5, -2, .infinity]))
        case 5: .string(pick(["", "a", "b"]))
        // Increments that add up to more than an Int64 make a debug build of the core panic (automerge/automerge#1851).
        case 6: .counter(pick([0, 1, -5, 1 << 40]))
        case 7: .text(pick(["", "Hello", "Hello world", "👍🏽 yes"]))
        case 8: pick([.bytes(Data([1, 2])), .timestamp(Date(timeIntervalSince1970: 1))])
        case 9, 10: .map(fields(depth: depth))
        default: .list(values(depth: depth))
        }
    }
}
