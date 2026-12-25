import Automerge
import Foundation
import Testing

@Suite struct UpdatingTests {
    @Test func aRecordKeepsItsEditsWhenOthersMove() throws {
        for nested in [false, true] {
            let document = Document()
            let users = try document.change { try $0.makeList("users", [["id": "Alice"], ["id": "Bob"]]) }.result
            let peer = document.snapshot.fork()
            guard case let .map(alice)? = try peer.snapshot[0, in: users] else { throw AutomergeError.wrongObjectType }
            try peer.change { try $0.set("note", to: "for Alice", in: alice) }
            let new: [AutomergeValue] = [["id": "Carol"], ["id": "Alice"], ["id": "Bob"]]
            try document.change { edit in
                if nested { try edit.update(.root, to: ["users": .list(new)]) } else { try edit.update(users, to: new) }
            }
            try document.merge(peer.snapshot)
            #expect(try document.snapshot.contents(of: users) == [
                ["id": "Carol"], ["id": "Alice", "note": "for Alice"], ["id": "Bob"],
            ])
        }
    }

    @Test func aCounterAddsTheDifference() throws {
        let document = Document()
        try document.change { try $0.set("count", to: .counter(0)) }
        let peer = document.snapshot.fork()
        try document.change { try $0.update(.root, to: ["count": .counter(1)]) }
        try peer.change { try $0.increment("count", by: 5) }
        try document.merge(peer.snapshot)
        #expect(try document.snapshot.contents() == ["count": .counter(6)])
    }

    @Test func unchangedValuesStayInConflict() throws {
        let document = Document()
        let peer = document.snapshot.fork()
        try document.change { try $0.set("key", to: 1) }
        try peer.change { try $0.set("key", to: 2) }
        try document.merge(peer.snapshot)
        let change = try document.change { try $0.update(.root, to: document.snapshot.contents()) }.event
        #expect(change.isEmpty)
        #expect(try document.snapshot.candidates("key").count == 2)
    }

    @Test func aFailedUpdateChangesNothing() throws {
        let document = Document()
        try document.change { edit in
            try edit.set("a", to: 1)
            #expect(throws: AutomergeError.dateOutOfRange) {
                try edit.update(.root, to: ["b": 1, "c": .timestamp(Date(timeIntervalSince1970: 1e300))])
            }
        }
        #expect(try document.snapshot.contents() == ["a": 1])
    }

    @Test func anObjectFromElsewhereIsUnknown() throws {
        let other = try Document().change { try $0.makeMap("map") }.result
        let document = Document()
        #expect(throws: AutomergeError.unknownObject) { try document.change { try $0.update(other, to: [:]) } }
    }
}

@Suite struct PendingChangeTests {
    @Test func onlyTheDocumentSavesChangesThatHaveToWait() throws {
        let sender = Document()
        let a = try sender.change { try $0.set("a", to: 1) }.event.after
        try sender.change { try $0.set("b", to: 2) }
        let first = try sender.snapshot(at: a).encodedChanges()
        let second = try sender.snapshot.encodedChanges(since: a)

        for start in [Document(), try Document(sender.snapshot(at: .empty).save())] {
            let snapshot = start.snapshot
            #expect(try start.apply(second).isEmpty)
            #expect(start.missingChanges() == a.hashes)
            for copy in [snapshot.fork(), try Document(snapshot.save())] {
                #expect(copy.missingChanges().isEmpty)
                try copy.apply(first)
                #expect(try copy.snapshot.contents() == ["a": 1])
            }
            let saved = try Document(start.save())
            try saved.apply(first)
            #expect(try saved.snapshot.contents() == ["a": 1, "b": 2])
        }
    }

    @Test func aForkKeepsTheSnapshotsAuthor() throws {
        let (alice, bob) = (AuthorID(uuid: UUID()), AuthorID(uuid: UUID()))
        let document = Document(author: alice)
        let change = try document.change { try $0.set("a", to: 1) }.event
        let snapshots = [document.snapshot, change.snapshot, try document.snapshot(at: .empty)]
        document.author = bob
        for snapshot in snapshots { #expect(snapshot.fork().author == alice) }
        #expect(document.snapshot.fork().author == bob)
    }
}

@Suite struct HistoryDifferenceTests {
    @Test func changesLeaveOutAnyOtherVersion() throws {
        let document = Document()
        let base = try document.change { try $0.set("base", to: 1) }.event.after
        let fork = document.snapshot.fork()
        let left = try document.change { try $0.set("left", to: 1) }.event.after
        let right = try fork.change { try $0.set("right", to: 1) }.event.after
        try document.merge(fork.snapshot)

        func check(_ version: Heads, since other: Heads, _ expected: Heads) throws {
            let snapshot = try document.snapshot(at: version)
            #expect(try snapshot.changes(since: other).map(\.hash) == Array(expected.hashes))
            let copy = try document.snapshot(at: other).fork()
            try copy.apply(snapshot.encodedChanges(since: other))
            #expect(copy.heads == Heads(other.hashes.union(expected.hashes).subtracting(
                expected.isEmpty || other != base ? [] : base.hashes
            )))
        }
        try check(left, since: right, left)
        try check(right, since: left, right)
        try check(left, since: base, left)
        try check(base, since: left, .empty)
        #expect(try document.snapshot(at: base).encodedChanges(since: left).isEmpty)
        #expect(try document.snapshot(at: left).changes().count == 2)
    }
}

@Suite struct TextBoundaryTests {
    @Test(arguments: [(TextEncoding.utf16, 1, 3), (.utf8, 1, 5)])
    func editsCantSplitACharacter(encoding: TextEncoding, start: Int, end: Int) throws {
        let document = Document(textEncoding: encoding)
        let text = try document.change { try $0.makeText("text", "A🌊B") }.result
        try document.change { edit in
            for inside in start + 1 ..< end {
                #expect(throws: AutomergeError.insideCharacter) { try edit.replace(inside ..< end, with: "X", in: text) }
                #expect(throws: AutomergeError.insideCharacter) { try edit.replace(start ..< inside, with: "X", in: text) }
                #expect(throws: AutomergeError.insideCharacter) { try edit.insert("X", at: inside, in: text) }
                #expect(throws: AutomergeError.insideCharacter) { try edit.insertBlock(at: inside, in: text) }
                #expect(throws: AutomergeError.insideCharacter) { try edit.mark(0 ..< inside, name: "bold", value: .bool(true), in: text) }
                #expect(throws: AutomergeError.insideCharacter) { try edit.unmark(inside ..< end, name: "bold", in: text) }
            }
            #expect(try edit.string(of: text) == "A🌊B")
            try edit.insert("1", at: end, in: text)
            try edit.replace(start ..< end, with: "2", in: text)
            #expect(try edit.string(of: text) == "A21B")
            try edit.insert("🌊", at: edit.count(of: text), in: text)
            #expect(try edit.string(of: text) == "A21B🌊")
            // A block marker takes three units in UTF-8.
            try edit.insertBlock(at: 0, in: text)
            if encoding == .utf8 {
                #expect(throws: AutomergeError.insideCharacter) { try edit.insert("X", at: 1, in: text) }
            }
        }
    }

    @Test(arguments: [TextEncoding.unicodeScalar, .graphemeCluster])
    func everyPositionIsABoundaryInCharacters(encoding: TextEncoding) throws {
        let document = Document(textEncoding: encoding)
        let text = try document.change { try $0.makeText("text", "e\u{301}🌊👨‍👩‍👧B") }.result
        for index in try 0 ... document.snapshot.count(of: text) {
            try document.snapshot.fork().change { edit in try edit.insert("X", at: index, in: text) }
        }
    }
}

@Test func keysThatSwiftCantTellApartThrow() throws {
    let document = Document()
    let text = try document.change { edit in
        try edit.set("é", to: 1)
        try edit.set("e\u{301}", to: 2)
        let text = try edit.makeText("text")
        let block = try edit.insertBlock(at: 0, in: text)
        try edit.set("é", to: 1, in: block)
        try edit.set("e\u{301}", to: 2, in: block)
        return text
    }.result
    let snapshot = document.snapshot
    #expect(try snapshot.entries().count == 3)
    #expect(throws: AutomergeError.equivalentKeys("é")) { try snapshot.contents() }
    #expect(throws: AutomergeError.equivalentKeys("é")) { try snapshot.block(at: 0, in: text) }
    #expect(throws: AutomergeError.equivalentKeys("é")) { try snapshot.spans(in: text) }
}

@Suite struct ConflictPatchTests {
    @Test func bothSidesReportAConflict() throws {
        let document = Document()
        let list = try document.change { try $0.makeList("list", [0]) }.result
        let peer = document.snapshot.fork()
        for (copy, value) in [(document, 1), (peer, 2)] {
            try copy.change { edit in
                try edit.set("key", to: .int(Int64(value)))
                try edit.set(at: 0, to: .int(Int64(value)), in: list)
            }
        }
        let (left, right) = (document.snapshot, peer.snapshot)
        for change in [try document.merge(right), try peer.merge(left)] {
            let conflicts = try change.patches().filter { if case .conflict = $0.action { true } else { false } }
            #expect(Set(conflicts.map(\.action)) == [.conflict(.key("key")), .conflict(.index(0))])
        }
        // A later value settles it.
        let settled = try document.change { try $0.set("key", to: 3) }.event
        #expect(try settled.patches().map(\.action) == [.set(.key("key"), .scalar(.int(3)))])
    }

    @Test func insertedElementsReportTheirConflicts() throws {
        let document = Document()
        let start = document.heads
        let list = try document.change { try $0.makeList("list", [0, 1, 2]) }.result
        let peer = document.snapshot.fork()
        try document.change { try $0.set(at: 1, to: 10, in: list) }
        try peer.change { try $0.set(at: 1, to: 20, in: list) }
        try document.merge(peer.snapshot)
        let actions = try document.snapshot.patches(from: start).map(\.action)
        #expect(actions.last == .conflict(.index(1)))
        #expect(actions.filter { if case .conflict = $0 { true } else { false } }.count == 1)
    }
}

@Test func valuesAndCountsCheckTheObject() throws {
    let document = Document()
    let other = Document()
    let list = try document.change { try $0.makeList("list", [1]) }.result
    #expect(throws: AutomergeError.unknownObject) { try other.snapshot.values(in: list) }
    try other.setActor(document.actor)
    // Now the ID names a map in the other document.
    try other.change { try $0.makeMap("map") }
    #expect(throws: AutomergeError.wrongObjectType) { try other.snapshot.values(in: list) }
    #expect(throws: AutomergeError.wrongObjectType) { try other.snapshot.count(of: list) }
}

@Test func descriptionsOfLongDataAndNumbers() {
    let data = Data(0 ..< 40).dropFirst(20)
    #expect(ScalarValue.bytes(data).description == "Data(1415161718191a1b1c1d1e1f20212223…)")
    #expect(ScalarValue.double(3.14159).description == "Double(3.14159)")
}

#if os(macOS)
/// A closure that borrows a transaction can't end it or swap it, which would keep edits after an error.
@Suite struct TransactionOwnershipTests {
    @Test func committingInsideChangeStopsTheApp() async {
        await #expect(processExitsWith: .failure) {
            Document().change { edit in
                edit.commit()
                edit = Document().begin()
            }
        }
    }

    @Test func rollingBackInsideAttemptStopsTheApp() async {
        await #expect(processExitsWith: .failure) {
            var transaction = Document().begin()
            transaction.attempt { edit in
                edit.rollback()
                edit = Document().begin()
            }
        }
    }

    @Test func swappingTheTransactionStopsTheApp() async {
        await #expect(processExitsWith: .failure) {
            Document().change { edit in edit = Document().begin() }
        }
    }

    @Test func theOwnerCanEndItAfterAttempt() throws {
        let document = Document()
        var transaction = document.begin()
        try transaction.attempt { try $0.set("a", to: 1) }
        transaction.commit()
        #expect(try document.snapshot.contents() == ["a": 1])
    }
}
#endif
