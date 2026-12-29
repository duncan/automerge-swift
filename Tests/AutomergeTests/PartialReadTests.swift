import Automerge
import Foundation
import Testing

/// Reading part of a map or list.
@Suite struct PartialReadTests {
    /// Every range has to give the same part of what a full read gives, in documents with conflicts and deletions.
    @Test(arguments: 1 ... 20 as ClosedRange<UInt64>)
    func rangesMatchAFullRead(seed: UInt64) throws {
        let (replicas, _) = try ConvergenceTests.scenario(seed: seed)
        let document = replicas[0]
        for replica in replicas.dropFirst() { try document.merge(replica.snapshot) }
        let history = try document.snapshot.changes()
        for change in [history[history.count / 3], history[history.count / 2]] {
            try expectRangesMatch(document.snapshot(at: Heads([change.hash])))
        }
        try expectRangesMatch(document.snapshot)

        let latest = document.snapshot
        try document.change { edit in
            try edit.set("m", to: "pending")
            try edit.set("list of three", to: [1, 2, 3])
            try expectRangesMatch(edit)
            // A snapshot doesn't see the open transaction.
            try expectRangesMatch(latest)
            #expect(try latest.entries("list of three"...).allSatisfy { $0.key != "list of three" })
        }
    }

    private func expectRangesMatch(_ reader: borrowing some DocumentReader & ~Copyable) throws {
        var values: [Value] = [.map(.root)]
        while let value = values.popLast() {
            if case let .map(map) = value {
                let all = try reader.entries(in: map)
                values += all.map(\.value)
                let bounds = ["", "a", "m", "zz", "é", "👍🏽"] + all.map(\.key) + all.map { $0.key + "\0" }
                for start in bounds {
                    let after = all.filter { !precedes($0.key, start) }
                    #expect(try reader.entries(start..., in: map).elementsEqual(after, by: ==))
                    for end in bounds where start <= end {
                        let expected = after.filter { precedes($0.key, end) }
                        #expect(try reader.entries(start ..< end, in: map).elementsEqual(expected, by: ==))
                    }
                }
            } else if case let .list(list) = value {
                let all = try reader.values(in: list)
                values += all
                for start in 0 ... all.count + 2 {
                    for end in start ... all.count + 3 {
                        #expect(try reader.values(start ..< end, in: list) == Array(all.dropFirst(start).prefix(end - start)))
                    }
                }
            }
        }
    }

    @Test func readsAGroupOfKeys() throws {
        let document = Document()
        let journal = try document.change {
            try $0.makeMap("journal", ["2026-09-30": 1, "2026-10-01": 2, "2026-10-31": 3, "2026-11-01": 4])
        }.result
        let october = try document.snapshot.entries("2026-10-01" ..< "2026-11-01", in: journal)
        #expect(october.map(\.key) == ["2026-10-01", "2026-10-31"])
    }

    /// Swift puts the first key before the second, and Automerge puts it after.
    @Test func aRangeThatIsBackwardsInAutomergeIsEmpty() throws {
        let (start, end) = ("\u{212B}", "\u{E9}") // The angstrom sign, which is equal to Å, and é.
        try #require(start < end && !precedes(start, end))
        let document = Document()
        try document.change { try $0.set(start, to: 1); try $0.set(end, to: 2) }
        #expect(try document.snapshot.entries(start ..< end).isEmpty)
        #expect(try document.snapshot.entries(end...).count == 2)
    }

    @Test func rejectsWhatAFullReadRejects() throws {
        let document = Document()
        let (map, list) = try document.change { try ($0.makeMap("map"), $0.makeList("list", [1])) }.result
        let snapshot = document.snapshot
        #expect(throws: AutomergeError.indexOutOfRange) { try snapshot.values(-1 ..< 1, in: list) }
        #expect(try snapshot.values(0 ..< .max, in: list) == [.scalar(.int(1))])
        #expect(try snapshot.values(.max ..< .max, in: list).isEmpty)
        #expect(throws: AutomergeError.unknownObject) { try Document().snapshot.entries("a"..., in: map) }
        #expect(throws: AutomergeError.unknownObject) { try Document().snapshot.values(0 ..< 1, in: list) }
        let wrong = try #require(MapID(list.description))
        #expect(throws: AutomergeError.wrongObjectType) { try snapshot.entries("a"..., in: wrong) }
    }
}

/// Finding the change behind a value.
@Suite struct ChangeOfOperationTests {
    @Test(arguments: 1 ... 20 as ClosedRange<UInt64>)
    func findsTheChangeOfEveryValue(seed: UInt64) throws {
        let (replicas, _) = try ConvergenceTests.scenario(seed: seed)
        let document = replicas[0]
        for replica in replicas.dropFirst() { try document.merge(replica.snapshot) }
        let snapshot = document.snapshot
        let changes = try snapshot.changes()
        let middle = try document.snapshot(at: Heads([changes[changes.count / 2].hash]))
        let earlier = try Set(middle.changes().map(\.hash))

        var (values, found) = ([Value.map(.root)], 0)
        func check(_ operation: OperationID) throws {
            let expected = try #require(changes.first {
                $0.actorID == operation.actor && $0.startOp ... $0.maxOp ~= operation.counter
            })
            #expect(snapshot.change(of: operation) == expected)
            #expect(middle.change(of: operation) == (earlier.contains(expected.hash) ? expected : nil))
            found += 1
        }
        while let value = values.popLast() {
            switch value {
            case let .map(map):
                for key in try snapshot.keys(in: map) {
                    for candidate in try snapshot.candidates(key, in: map) {
                        values.append(candidate.value)
                        try check(candidate.id)
                    }
                }
            case let .list(list):
                values += try snapshot.values(in: list)
                for element in try snapshot.elementIDs(0 ..< snapshot.count(of: list), in: list) {
                    try check(element.operation)
                }
            case let .text(text):
                for element in try snapshot.elementIDs(0 ..< snapshot.count(of: text), in: text) {
                    try check(element.operation)
                }
            case .scalar: break
            }
        }
        #expect(found > 0)
    }

    @Test func namesWhoSetEachConflictingValue() throws {
        let (alice, bob) = (AuthorID(uuid: UUID()), AuthorID(uuid: UUID()))
        let mine = Document(author: alice)
        try mine.change { try $0.set("start", to: true) }
        let theirs = mine.snapshot.fork()
        theirs.author = bob
        try mine.change(message: "Mine") { try $0.set("shop", to: "Corner") }
        try theirs.change(message: "Theirs") { try $0.set("shop", to: "Market") }
        try mine.merge(theirs.snapshot)
        let snapshot = try Document(mine.save()).snapshot
        let found = try snapshot.candidates("shop").map { ($0.value.stringValue, snapshot.change(of: $0.id)) }
        #expect(Set(found.map { "\($0.0 ?? "") \($0.1?.message ?? "")" }) == ["Corner Mine", "Market Theirs"])
        #expect(Set(found.compactMap { $0.1?.author }) == [alice, bob])
    }

    @Test func leavesOutWhatTheVersionDoesNotHave() throws {
        let document = Document()
        let empty = document.snapshot
        try document.change { edit in
            try edit.set("key", to: 1)
            let id = try #require(try edit.candidates("key").first).id
            #expect(document.snapshot.change(of: id) == nil)
        }
        let id = try #require(try document.snapshot.candidates("key").first).id
        #expect(empty.change(of: id) == nil)
        #expect(Document().snapshot.change(of: id) == nil)
        #expect(document.snapshot.change(of: id)?.hash == document.heads.hashes.first)
        let missing = try #require(OperationID("\(id.counter + 1)@\(id.actor)"))
        #expect(document.snapshot.change(of: missing) == nil)
        // An increment leaves a counter with the change that set it.
        try document.change(message: "Set") { try $0.set("count", to: .counter(1)) }
        try document.change(message: "Add") { try $0.increment("count", by: 1) }
        let counter = try #require(try document.snapshot.candidates("count").first)
        #expect(document.snapshot.change(of: counter.id)?.message == "Set")
    }
}

/// Whether Automerge sorts one key before another.
private func precedes(_ first: String, _ second: String) -> Bool {
    first.utf8.lexicographicallyPrecedes(second.utf8)
}
