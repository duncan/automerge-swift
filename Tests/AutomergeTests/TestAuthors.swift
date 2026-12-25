@testable import Automerge
import XCTest

class AuthorsTestCase: XCTestCase {
    let alice = AuthorID(data: Data("alice".utf8))!
    let bob = AuthorID(data: Data("bob".utf8))!
    /// Sorts after `alice` and `bob`, so tests that record it first show that ``Document/authors`` is sorted.
    let zed = AuthorID(data: Data("zed".utf8))!

    /// Makes a change and returns it.
    private func makeChange(_ doc: Document, key: String = "key", value: String = "value") throws -> Change {
        try doc.change { try $0.set(key, to: .string(value)) }
        let hash = try XCTUnwrap(doc.heads.hashes.first)
        return try XCTUnwrap(doc.snapshot.change(hash))
    }

    func testAnAuthorIDCantBeEmpty() {
        XCTAssertNil(AuthorID(data: Data()))
        XCTAssertEqual(alice.data, Data("alice".utf8))
        XCTAssertEqual(alice.description, "616C696365")
    }

    func testADocumentHasNoAuthorUntilOneIsSet() throws {
        let doc = Document()
        XCTAssertNil(doc.author)
        let change = try makeChange(doc)
        XCTAssertNil(change.recordedAuthor)
        XCTAssertNil(doc.snapshot.author(of: doc.actor))
        XCTAssertEqual(doc.snapshot.authors, [])
    }

    func testTheFirstChangeRecordsTheAuthor() throws {
        let doc = Document()
        doc.author = alice
        XCTAssertEqual(doc.author, alice)
        XCTAssertEqual(doc.snapshot.authors, [], "The author isn't recorded until a change is")

        let change = try makeChange(doc)
        XCTAssertEqual(change.recordedAuthor, alice)
        XCTAssertEqual(change.actorID, doc.actor)
        XCTAssertEqual(doc.snapshot.author(of: doc.actor), alice)
        XCTAssertEqual(doc.snapshot.authors, [alice])
        XCTAssertEqual(doc.snapshot.actors(of: alice), [doc.actor])
        XCTAssertEqual(doc.snapshot.actors(of: bob), [])
    }

    func testLookupsReadOnlyCommittedChanges() throws {
        let doc = Document()
        doc.author = alice
        var transaction = doc.begin()
        try transaction.set("key", to: .string("value"))

        XCTAssertEqual(doc.snapshot.authors, [], "An open transaction isn't listed")
        XCTAssertNil(doc.snapshot.author(of: doc.actor))
        XCTAssertEqual(doc.snapshot.actors(of: alice), [])

        let timestamp = Date(timeIntervalSince1970: 1000)
        transaction.commit(message: "first", at: timestamp)
        XCTAssertEqual(doc.snapshot.authors, [alice])
        XCTAssertEqual(doc.snapshot.author(of: doc.actor), alice)
        XCTAssertEqual(doc.snapshot.actors(of: alice), [doc.actor])

        let change = try XCTUnwrap(doc.snapshot.change(XCTUnwrap(doc.heads.hashes.first)))
        XCTAssertEqual(change.message, "first")
        XCTAssertEqual(change.timestamp, timestamp)
        XCTAssertEqual(change.recordedAuthor, alice)
    }

    func testOnlyAnActorsFirstChangeCarriesTheAuthor() throws {
        let doc = Document()
        doc.author = alice
        let first = try makeChange(doc, value: "one")
        let second = try makeChange(doc, value: "two")

        XCTAssertEqual(first.recordedAuthor, alice)
        XCTAssertNil(second.recordedAuthor)
        XCTAssertEqual(doc.snapshot.author(of: second.actorID), alice, "The actor's author covers all its changes")
    }

    func testSettingADifferentAuthorGivesTheDocumentANewActor() throws {
        let doc = Document()
        let original = doc.actor
        doc.author = alice
        let alicesActor = doc.actor
        XCTAssertNotEqual(alicesActor, original)

        doc.author = alice
        XCTAssertEqual(doc.actor, alicesActor, "Setting the same author keeps the actor")

        doc.author = bob
        let bobsActor = doc.actor
        XCTAssertNotEqual(bobsActor, alicesActor)

        doc.author = nil
        XCTAssertNil(doc.author)
        XCTAssertNotEqual(doc.actor, bobsActor, "Removing the author also gives a new actor")
    }

    func testSettingTheAuthorAndThenTheActorKeepsTheChosenActor() throws {
        let chosen = ActorID()
        let doc = Document()
        doc.author = alice
        try doc.setActor(chosen)

        let change = try makeChange(doc)
        XCTAssertEqual(doc.actor, chosen)
        XCTAssertEqual(change.actorID, chosen)
        XCTAssertEqual(change.recordedAuthor, alice)
        XCTAssertEqual(doc.snapshot.author(of: chosen), alice)
    }

    func testSettingTheActorAndThenTheAuthorReplacesTheChosenActor() throws {
        let chosen = ActorID()
        let doc = Document()
        try doc.setActor(chosen)
        doc.author = alice

        let change = try makeChange(doc)
        XCTAssertNotEqual(change.actorID, chosen)
        XCTAssertEqual(change.recordedAuthor, alice)
    }

    func testAnActorWithChangesUnderNoAuthorCantTakeOne() throws {
        let chosen = ActorID()
        let doc = Document()
        try doc.setActor(chosen)
        _ = try makeChange(doc, value: "one")

        doc.author = alice
        let alicesActor = doc.actor
        XCTAssertThrowsError(try doc.setActor(chosen))
        XCTAssertEqual(doc.actor, alicesActor, "A refused actor leaves the current one")

        let change = try makeChange(doc, value: "two")
        XCTAssertEqual(change.actorID, alicesActor)
        XCTAssertEqual(change.recordedAuthor, alice)
        XCTAssertNil(doc.snapshot.author(of: chosen))
    }

    func testAnActorCantBeReusedByAnotherAuthor() throws {
        let reused = ActorID()
        let doc = Document()
        doc.author = alice
        try doc.setActor(reused)
        _ = try makeChange(doc, value: "alice")

        let loaded = try Document(doc.snapshot.save(), author: bob)
        XCTAssertThrowsError(try loaded.setActor(reused))
        _ = try makeChange(loaded, value: "bob")
        XCTAssertEqual(loaded.snapshot.author(of: reused), alice)
        XCTAssertEqual(loaded.snapshot.authors, [alice, bob])

        let anonymous = try Document(doc.snapshot.save())
        XCTAssertThrowsError(try anonymous.setActor(reused), "A document with no author can't use it either")
    }

    func testAnActorCanBeReusedWithTheSameAuthor() throws {
        let reused = ActorID()
        let doc = Document()
        doc.author = alice
        try doc.setActor(reused)
        _ = try makeChange(doc, value: "one")

        let loaded = try Document(doc.snapshot.save())
        loaded.author = alice
        try loaded.setActor(reused)
        _ = try makeChange(loaded, value: "two")

        XCTAssertEqual(loaded.snapshot.author(of: reused), alice)
        XCTAssertEqual(loaded.snapshot.authors, [alice])
        try doc.merge(loaded.snapshot)
        XCTAssertEqual(doc.snapshot.actors(of: alice), [reused])
    }

    func testChangesBeforeSettingTheAuthorKeepThePreviousActor() throws {
        let doc = Document()
        let original = doc.actor
        try doc.change { try $0.set("key", to: .string("before")) }
        doc.author = alice
        _ = try makeChange(doc, value: "after")

        let actors = try doc.snapshot.changes().map(\.hash).compactMap { doc.snapshot.change($0)?.actorID }
        XCTAssertEqual(actors, [original, doc.actor])
        XCTAssertNil(doc.snapshot.author(of: original))
        XCTAssertEqual(doc.snapshot.author(of: doc.actor), alice)
    }

    func testAnEmptyAuthorFromAnotherPeerCanBeRead() throws {
        // AuthorID(data:) refuses empty bytes, but automerge allows an empty author, so another peer's
        // change can record one.
        let empty = AuthorID(ffi: [])
        let peer = Document()
        peer.author = empty
        _ = try makeChange(peer)

        let doc = try Document(peer.snapshot.save())
        let change = try XCTUnwrap(doc.snapshot.change(XCTUnwrap(doc.heads.hashes.first)))
        XCTAssertEqual(change.recordedAuthor?.data, Data())
        XCTAssertEqual(doc.snapshot.authors, [empty])
        XCTAssertEqual(doc.snapshot.author(of: peer.actor), empty)
        XCTAssertEqual(doc.snapshot.actors(of: empty), [peer.actor])
        XCTAssertNil(AuthorID(data: Data()), "Empty bytes still can't make a new author ID")
    }

    func testAuthorsAreSortedByTheirBytes() throws {
        let doc = Document()
        doc.author = zed
        _ = try makeChange(doc, value: "zed")
        doc.author = alice
        _ = try makeChange(doc, value: "alice")

        XCTAssertEqual(doc.snapshot.authors, [alice, zed])
    }

    func testAuthorsSurviveSavingAndLoading() throws {
        let doc = Document()
        doc.author = zed
        _ = try makeChange(doc, value: "one")
        _ = try makeChange(doc, value: "two")
        let zedsActor = doc.actor
        doc.author = alice
        _ = try makeChange(doc, value: "three")
        let alicesActor = doc.actor

        // save() compacts the changes into a single document chunk.
        let loaded = try Document(doc.snapshot.save())
        XCTAssertNil(loaded.author, "A loaded document has no author until one is set")
        XCTAssertEqual(loaded.snapshot.authors, [alice, zed])
        XCTAssertEqual(loaded.snapshot.author(of: zedsActor), zed)
        XCTAssertEqual(loaded.snapshot.author(of: alicesActor), alice)
        XCTAssertEqual(loaded.snapshot.actors(of: zed), [zedsActor])

        let authors = try loaded.snapshot.changes().map(\.hash).map { loaded.snapshot.change($0)?.recordedAuthor }
        XCTAssertEqual(authors, [zed, nil, alice])
    }

    func testAuthorsSurviveIncrementalChanges() throws {
        let doc = Document()
        doc.author = alice
        _ = try makeChange(doc)

        let other = Document()
        try other.apply(doc.snapshot.encodedChanges(since: .empty))
        XCTAssertEqual(other.snapshot.authors, [alice])
        XCTAssertEqual(other.snapshot.author(of: doc.actor), alice)
    }

    func testAuthorsCarryAcrossAMerge() throws {
        let doc = Document()
        doc.author = zed
        _ = try makeChange(doc, key: "a")

        let copy = doc.snapshot.fork()
        copy.author = alice
        _ = try makeChange(copy, key: "b")

        try doc.merge(copy.snapshot)
        XCTAssertEqual(doc.snapshot.authors, [alice, zed])
        XCTAssertEqual(doc.snapshot.author(of: copy.actor), alice)
        XCTAssertEqual(doc.snapshot.actors(of: alice), [copy.actor])
    }

    func testAuthorsCarryAcrossSync() throws {
        let doc = Document()
        doc.author = alice
        _ = try makeChange(doc)

        let peer = Document()
        let docState = SyncState()
        let peerState = SyncState()
        var exchanged = true
        while exchanged {
            exchanged = false
            if let message = doc.syncMessage(for: docState) {
                try peer.receiveSyncMessage(message, from: peerState)
                exchanged = true
            }
            if let message = peer.syncMessage(for: peerState) {
                try doc.receiveSyncMessage(message, from: docState)
                exchanged = true
            }
        }

        XCTAssertEqual(peer.heads, doc.heads)
        XCTAssertEqual(peer.snapshot.authors, [alice])
        XCTAssertEqual(peer.snapshot.author(of: doc.actor), alice)
    }

    func testAForkKeepsTheAuthorWithItsOwnActor() throws {
        let doc = Document()
        doc.author = alice
        _ = try makeChange(doc)

        let copy = doc.snapshot.fork()
        XCTAssertNotEqual(copy.actor, doc.actor)
        XCTAssertEqual(copy.author, alice)
        let change = try makeChange(copy, key: "other")
        XCTAssertEqual(change.recordedAuthor, alice)
        XCTAssertEqual(Set(copy.snapshot.actors(of: alice)), [doc.actor, copy.actor])
    }

    func testAForkAtEarlierHeadsKeepsTheAuthor() throws {
        let doc = Document()
        doc.author = alice
        _ = try makeChange(doc, value: "one")
        let earlier = doc.heads
        _ = try makeChange(doc, value: "two")

        let copy = try doc.snapshot(at: earlier).fork()
        XCTAssertEqual(copy.heads, earlier)
        XCTAssertNotEqual(copy.actor, doc.actor)
        XCTAssertEqual(copy.author, alice)
        XCTAssertEqual(copy.snapshot.authors, [alice], "The copy keeps the authors its changes record")
        let change = try makeChange(copy, key: "other")
        XCTAssertEqual(change.recordedAuthor, alice)
        XCTAssertEqual(Set(copy.snapshot.actors(of: alice)), [doc.actor, copy.actor])
    }

    func testAForkAtOfADocumentWithNoAuthorHasNone() throws {
        let doc = Document()
        _ = try makeChange(doc)
        let copy = try doc.snapshot(at: doc.heads).fork()
        XCTAssertNil(copy.author)
        XCTAssertNil(try makeChange(copy, key: "other").recordedAuthor)
    }

    func testAnAuthorIDFromAUUIDHoldsItsBytes() {
        let uuid = UUID()
        let author = AuthorID(uuid: uuid)
        XCTAssertEqual(author.data, withUnsafeBytes(of: uuid.uuid) { Data($0) })
        XCTAssertEqual(author, AuthorID(uuid: uuid))
    }

    func testAnAuthorIDCantBeLongerThanTheMaximum() {
        XCTAssertNotNil(AuthorID(data: Data(repeating: 1, count: AuthorID.maximumByteCount)))
        XCTAssertNil(AuthorID(data: Data(repeating: 1, count: AuthorID.maximumByteCount + 1)))
    }

    func testANewDocumentTakesAnAuthor() throws {
        let doc = Document(author: alice)
        XCTAssertEqual(doc.author, alice)
        XCTAssertEqual(try makeChange(doc).recordedAuthor, alice)
    }

    func testALoadedDocumentTakesAnAuthor() throws {
        let original = Document(author: alice)
        _ = try makeChange(original)
        let saved = original.snapshot.save()

        let loaded = try Document(saved, author: bob)
        XCTAssertEqual(loaded.author, bob)
        XCTAssertNotEqual(loaded.actor, original.actor)
        _ = try makeChange(loaded, key: "other")
        XCTAssertEqual(loaded.snapshot.authors, [alice, bob])

        let encoded = try Document(saved, textEncoding: .utf16, author: bob)
        XCTAssertEqual(encoded.author, bob)
        XCTAssertNil(try Document(saved).author)
    }

    func testTheAuthorOfAChangeCoversEveryChangeOfItsActor() throws {
        // Mirrors the example in the AuthorID documentation.
        let doc = Document(author: alice)
        try doc.change { try $0.set("one", to: .string("one")) }
        try doc.change { try $0.set("two", to: .string("two")) }

        let changes = try doc.snapshot.changes().map(\.hash).compactMap { doc.snapshot.change($0) }
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.map(\.recordedAuthor), [alice, nil])
        XCTAssertEqual(changes.map { doc.snapshot.author(of: $0.actorID) }, [alice, alice])

        let unattributed = Document()
        let change = try makeChange(unattributed)
        XCTAssertNil(unattributed.snapshot.author(of: change.actorID))
    }

    func testTwoFirstChangesForOneActorDontMerge() throws {
        let shared = ActorID()
        let first = Document()
        first.author = alice
        try first.setActor(shared)
        _ = try makeChange(first, value: "alice")

        let second = Document()
        second.author = bob
        try second.setActor(shared)
        _ = try makeChange(second, value: "bob")

        // Automerge records an author only with an actor's first change, so two authors for one actor means two
        // first changes for it, which the merge rejects as a duplicate sequence number.
        XCTAssertThrowsError(try first.merge(second.snapshot))
        XCTAssertEqual(first.snapshot.author(of: shared), alice)
        XCTAssertEqual(first.snapshot.authors, [alice])
    }
}
