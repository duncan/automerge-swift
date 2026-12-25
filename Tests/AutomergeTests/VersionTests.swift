@testable import Automerge
import Foundation
import Testing

@Test func pathsDontChangeWithTheDocument() throws {
    let document = Document()
    let (list, map) = try document.change { edit in
        let list = try edit.makeList("list")
        return try (list, edit.insertMap(["k": 1], at: 0, in: list))
    }.result
    let snapshot = document.snapshot
    try document.change { try $0.insert("first", at: 0, in: list) }
    let later = document.snapshot
    var transaction = document.begin()
    try transaction.insert("second", at: 0, in: list)
    #expect(try snapshot.path(to: map).map(\.prop) == [.key("list"), .index(0)])
    #expect(try later.path(to: map).map(\.prop) == [.key("list"), .index(1)])
    #expect(try transaction.path(to: map).map(\.prop) == [.key("list"), .index(2)])
}

@Test func aVersionLeavesOutChangesThatOthersInclude() throws {
    let document = Document()
    let first = try document.change { try $0.set("a", to: 1) }.change.after
    let second = try document.change { try $0.set("a", to: 2) }.change.after
    let both = Heads(first.hashes.union(second.hashes))
    #expect(try document.snapshot(at: both).heads == second)
    #expect(try document.snapshot.snapshot(at: both).heads == second)

    let fork = try document.snapshot(at: first).fork()
    let other = try fork.change { try $0.set("b", to: 1) }.change.after
    try document.merge(fork.snapshot)
    let concurrent = Heads(second.hashes.union(other.hashes))
    #expect(try document.snapshot(at: Heads(concurrent.hashes.union(first.hashes))).heads == concurrent)
}

/// If two merges each locked their own document first, both would wait forever.
@Test(.timeLimit(.minutes(1))) func mergingInOppositeDirectionsFinishes() async throws {
    let one = Document()
    try one.change { try $0.set("a", to: 1) }
    let snapshots = (one.snapshot, one.snapshot.fork().snapshot)
    await withTaskGroup { group in
        for (mine, theirs) in [snapshots, (snapshots.1, snapshots.0)] {
            group.addTask {
                do {
                    for _ in 0 ..< 3000 { _ = try Document(core: mine.core).merge(theirs) }
                } catch { Issue.record(error) }
            }
        }
    }
}

@Test func aSnapshotKnowsItsTextEncoding() {
    #expect(Document(textEncoding: .utf16).snapshot.textEncoding == .utf16)
}
