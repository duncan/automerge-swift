import Automerge
import XCTest

final class SavedObjectIDTests: XCTestCase {
    private func document() throws -> (doc: Document, map: MapID, list: ListID, text: TextID) {
        let doc = Document()
        try doc.setActor(XCTUnwrap(ActorID(data: Data([0xAB, 0x0C]))))
        let ids = try doc.change { edit in
            try (edit.makeMap("map", ["key": 1]), edit.makeList("list", ["a", "b"]), edit.makeText("text", "abc"))
        }.result
        return (doc, ids.0, ids.1, ids.2)
    }

    func testIDsUseTheFormOfTheOtherLibraries() throws {
        let (_, map, _, _) = try document()
        XCTAssertEqual(map.description, "1@ab0c")
        XCTAssertEqual(AnyObjectID(map).description, "1@ab0c")
        XCTAssertEqual(MapID.root.description, "_root")
        XCTAssertEqual(map.debugDescription, "1@ab0c")
        XCTAssertEqual(AnyObjectID(map).debugDescription, "1@ab0c")
        XCTAssertEqual(MapID("_root"), .root)
        XCTAssertEqual(AnyObjectID("_root"), AnyObjectID(MapID.root))
        XCTAssertNil(ListID("_root"))
        XCTAssertNil(TextID("_root"))
    }

    func testASavedIDOpensTheSameObjectInAReloadedDocument() throws {
        let (doc, map, list, text) = try document()
        let saved = try JSONEncoder().encode([map.description, list.description, text.description])
        let reloaded = try Document(doc.save())
        let ids = try JSONDecoder().decode([String].self, from: saved)

        XCTAssertEqual(try reloaded.snapshot["key", in: XCTUnwrap(MapID(ids[0]))]?.intValue, 1)
        XCTAssertEqual(try reloaded.snapshot.count(of: XCTUnwrap(ListID(ids[1]))), 2)
        let restored = try XCTUnwrap(TextID(ids[2]))
        XCTAssertEqual(restored, text)
        XCTAssertEqual(Set([restored, text]).count, 1)
        try reloaded.change { try $0.append("d", to: restored) }
        XCTAssertEqual(try reloaded.snapshot.string(of: text), "abcd")
    }

    func testCopiesExchangeIDsAfterAMergeReordersTheirActors() throws {
        let (doc, _, _, text) = try document()
        let other = doc.snapshot.fork()
        try other.setActor(XCTUnwrap(ActorID(data: Data([0x00]))))
        let theirs = try other.change { try $0.makeText("theirs", "hi") }.result
        try doc.merge(other.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: XCTUnwrap(TextID(theirs.description))), "hi")
        XCTAssertEqual(try other.snapshot.string(of: XCTUnwrap(TextID(text.description))), "abc")
        XCTAssertEqual(try doc.snapshot["text"]?.textID?.description, text.description)
    }

    func testIDsAreCodableAsText() throws {
        struct Saved: Codable, Equatable {
            var root = MapID.root
            var text: TextID
            var any: AnyObjectID
            var operation: OperationID
        }
        let (doc, _, list, text) = try document()
        let operation = try XCTUnwrap(doc.snapshot.candidates("text").first).id
        XCTAssertEqual(operation.description, text.description)
        let saved = Saved(text: text, any: AnyObjectID(list), operation: operation)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(saved)
        XCTAssertEqual(
            String(decoding: data, as: UTF8.self),
            #"{"any":"\#(list)","operation":"\#(text)","root":"_root","text":"\#(text)"}"#)
        XCTAssertEqual(try JSONDecoder().decode(Saved.self, from: data), saved)

        func decode<T: Decodable>(_ type: T.Type, _ json: String) {
            XCTAssertThrowsError(try JSONDecoder().decode([T].self, from: Data(json.utf8)), json) {
                XCTAssertTrue($0 is DecodingError, "\($0)")
            }
        }
        for json in [#"["nope"]"#, #"["0@aa"]"#, "[1]", "[null]"] {
            decode(MapID.self, json)
            decode(AnyObjectID.self, json)
            decode(OperationID.self, json)
        }
        decode(TextID.self, #"["_root"]"#)
        decode(OperationID.self, #"["_root"]"#)
    }

    func testTextThatIsNotAnIDIsRefused() throws {
        let (_, _, _, text) = try document()
        for string in [
            "", "@", "1", "1@a", "1@zz", "@aa", "0@aa", "-1@aa", "+1@aa", "01@aa", "1@AA", " 1@aa", "1@aa ", "1@aa@bb",
            "1@aa\n", "é@aa", "1@é", "1@a\u{301}a", "💡", "root", "_ROOT", "4294967296@aa", "18446744073709551616@aa",
            "1002ab0c0001",
        ] {
            XCTAssertNil(MapID(string), string)
            XCTAssertNil(AnyObjectID(string), string)
            XCTAssertNil(OperationID(string), string)
            XCTAssertNil(ElementID(string, in: text), string)
        }
        // An actor can be empty, or longer than the ones that ActorID creates.
        for string in ["1@", "4294967295@aa", "7@" + String(repeating: "ab", count: 200)] {
            XCTAssertEqual(AnyObjectID(string)?.description, string)
            XCTAssertEqual(OperationID(string)?.description, string)
        }
    }

    func testAnUntypedIDBecomesTyped() throws {
        let (doc, map, list, text) = try document()
        XCTAssertEqual(try doc.snapshot.object(AnyObjectID(map)), .map(map))
        XCTAssertEqual(try doc.snapshot.object(AnyObjectID(list)), .list(list))
        XCTAssertEqual(try doc.snapshot.object(AnyObjectID(text)), .text(text))
        XCTAssertEqual(try doc.snapshot.object(AnyObjectID(MapID.root)), .map(.root))

        let patches = try doc.change { try $0.append("d", to: text) }.event.patches()
        XCTAssertEqual(try doc.snapshot.object(XCTUnwrap(patches.first).object).textID, text)
        try doc.change { edit in
            XCTAssertEqual(try edit.object(AnyObjectID(text)).textID, text)
        }
        // The second is an operation that didn't make an object, and the others aren't in this document.
        for string in ["99@ab0c", "2@ab0c", "1@ff", "4294967295@ab0c"] {
            XCTAssertThrowsError(try doc.snapshot.object(XCTUnwrap(AnyObjectID(string))), string) {
                XCTAssertEqual($0 as? AutomergeError, .unknownObject)
            }
        }
    }

    func testASnapshotFindsOnlyTheObjectsInItsVersion() throws {
        let (doc, _, _, text) = try document()
        let before = doc.snapshot
        func assertUnknown(_ id: AnyObjectID, _ snapshot: Snapshot, line: UInt = #line) {
            XCTAssertThrowsError(try snapshot.object(id), line: line) {
                XCTAssertEqual($0 as? AutomergeError, .unknownObject, line: line)
            }
        }

        var transaction = doc.begin()
        let pending = try AnyObjectID(transaction.makeList("later"))
        XCTAssertNotNil(try transaction.object(pending).listID)
        assertUnknown(pending, before)
        XCTAssertEqual(try before.object(AnyObjectID(text)), .text(text))
        transaction.rollback()
        assertUnknown(pending, before)

        let later = try AnyObjectID(doc.change { try $0.makeList("later") }.result)
        XCTAssertNotNil(try doc.snapshot.object(later).listID)
        assertUnknown(later, before)
        assertUnknown(later, try doc.snapshot(at: before.heads))
        assertUnknown(AnyObjectID(text), try doc.snapshot(at: .empty))
        XCTAssertEqual(try doc.snapshot(at: .empty).object(AnyObjectID(MapID.root)), .map(.root))

        // A removed object still has a kind.
        try doc.change { try $0.remove("text") }
        XCTAssertEqual(try doc.snapshot.object(AnyObjectID(text)), .text(text))
    }

    func testAnElementIDReadBackInAnotherObjectIsAnotherID() throws {
        let (doc, _, list, text) = try document()
        let element = try XCTUnwrap(doc.snapshot.elementIDs(0 ..< 1, in: text).first)
        let elsewhere = try XCTUnwrap(ElementID(element.description, in: list))
        XCTAssertNotEqual(elsewhere, element)
        XCTAssertEqual(Set([elsewhere, element]).count, 2)
        XCTAssertEqual(try doc.snapshot.position(of: element, in: text), 0)
        XCTAssertNil(try doc.snapshot.position(of: elsewhere, in: text))
    }

    func testASavedElementIDFindsItsElement() throws {
        let (doc, _, list, text) = try document()
        let element = try XCTUnwrap(doc.snapshot.elementIDs(1 ..< 2, in: text).first)
        let restored = try XCTUnwrap(ElementID(element.description, in: XCTUnwrap(TextID(text.description))))
        XCTAssertEqual(restored, element)

        let reloaded = try Document(doc.save())
        try reloaded.change { try $0.insert("xy", at: 0, in: text) }
        XCTAssertEqual(try reloaded.snapshot.position(of: restored, in: text), 3)
        XCTAssertNil(try reloaded.snapshot.position(of: restored, in: list))
        try reloaded.change { try $0.remove(3 ..< 4, from: text) }
        XCTAssertNil(try reloaded.snapshot.position(of: restored, in: text))
    }

    /// Saved text can name any operation as any kind of object, so each use of it has to work or give an ordinary error.
    /// A panic in the core arrives as `unexpected`.
    func testAnyIDIsSafeToUseAsAnyKind() throws {
        let (doc, _, _, text) = try document()
        try doc.change { edit in
            try edit.mark(0 ..< 2, name: "bold", value: .bool(true), expand: .both, in: text)
            _ = try edit.insertBlock(at: 1, in: text)
            try edit.set("counter", to: .counter(1))
            try edit.increment("counter")
            try edit.remove("map")
        }
        let past = try doc.snapshot(at: doc.heads)
        try doc.change { try $0.remove(0 ..< 2, from: text) }

        func safely(_ id: String, line: UInt = #line, _ body: () throws -> Void) {
            do { try body() } catch {
                if case .unexpected? = error as? AutomergeError { XCTFail("\(id): \(error)", line: line) }
            }
        }
        func elements<Kind: SequenceObject>(_ id: String, _ object: ObjectID<Kind>, _ snapshot: Snapshot) throws {
            safely(id) { _ = try snapshot.count(of: object) }
            safely(id) { _ = try snapshot.path(to: object) }
            safely(id) { _ = try snapshot.patches(from: .empty, in: object) }
            safely(id) { _ = try snapshot.elementIDs(0 ..< 9, in: object) }
            safely(id) { _ = try snapshot.cursor(at: 0, in: object) }
            safely(id) { _ = try snapshot.cursor(at: 1, in: object) }
            safely(id) { _ = try snapshot.position(of: .end, in: object) }
            for string in (1 ... 25).map({ "\($0)@ab0c" }) + ["1@ff", "4294967295@ab0c"] {
                let element = try XCTUnwrap(ElementID(string, in: object))
                safely("\(string) in \(id)") {
                    if let position = try snapshot.position(of: element, in: object) {
                        XCTAssertEqual(try snapshot.elementIDs(position ..< position + 1, in: object), [element])
                    }
                }
            }
        }
        for id in ["_root", "1@", "1@ff", "4294967295@ab0c"] + (1 ... 25).map({ "\($0)@ab0c" }) {
            for snapshot in [past, doc.snapshot, try doc.snapshot(at: .empty)] {
                if let map = MapID(id) {
                    safely(id) { _ = try snapshot["key", in: map] }
                    safely(id) { _ = try snapshot.candidates("key", in: map) }
                    safely(id) { _ = try snapshot.entries(in: map) }
                    safely(id) { _ = try snapshot.contents(of: map) }
                    safely(id) { _ = try snapshot.count(of: map) }
                    safely(id) { _ = try snapshot.path(to: map) }
                    safely(id) { _ = try snapshot.patches(from: .empty, in: map) }
                }
                if let list = ListID(id) {
                    safely(id) { _ = try snapshot[0, in: list] }
                    safely(id) { _ = try snapshot.values(in: list) }
                    safely(id) { _ = try snapshot.contents(of: list) }
                    safely(id) { _ = try snapshot.candidates(at: 0, in: list) }
                    try elements(id, list, snapshot)
                }
                if let text = TextID(id) {
                    safely(id) { _ = try snapshot.string(of: text) }
                    safely(id) { _ = try snapshot.spans(in: text) }
                    safely(id) { _ = try snapshot.marks(in: text) }
                    safely(id) { _ = try snapshot.block(at: 0, in: text) }
                    try elements(id, text, snapshot)
                }
            }
            // Edit a copy, so that each ID meets the same document.
            let copy = doc.snapshot.fork()
            if let map = MapID(id) {
                safely(id) { try copy.change { try $0.set("key", to: 1, in: map) } }
                safely(id) { try copy.change { try $0.update(map, to: ["key": 2]) } }
                safely(id) { try copy.change { try $0.remove("key", from: map) } }
            }
            if let list = ListID(id) {
                safely(id) { try copy.change { try $0.insert(1, at: 0, in: list) } }
                safely(id) { try copy.change { try $0.update(list, to: [1, 2]) } }
                safely(id) { try copy.change { try $0.remove(at: 0, from: list) } }
            }
            if let text = TextID(id) {
                safely(id) { try copy.change { try $0.insert("x", at: 0, in: text) } }
                safely(id) { try copy.change { try $0.update(text, to: "new") } }
                safely(id) { try copy.change { try $0.mark(0 ..< 1, name: "m", value: .null, in: text) } }
                safely(id) { _ = try copy.change { try $0.insertBlock(at: 0, in: text) } }
            }
        }
    }
}
