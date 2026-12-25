import Automerge
import Foundation
import XCTest

class ForkAndMergeTestCase: XCTestCase {
    func testForkAndMerge() throws {
        let doc = Document()
        try doc.change { try $0.set("key1", to: .string("one")) }

        let doc2 = doc.snapshot.fork()
        // verify the forked document has a different ActorID
        XCTAssertNotEqual(doc2.actor, doc.actor)

        try doc2.change { try $0.set("key2", to: .string("two")) }

        try doc.change { try $0.set("key3", to: .string("three")) }

        try doc.merge(doc2.snapshot)

        XCTAssertEqual(try! doc.snapshot["key1"]!, .scalar(.string("one")))
        XCTAssertEqual(try! doc.snapshot["key2"]!, .scalar(.string("two")))
        XCTAssertEqual(try! doc.snapshot["key3"]!, .scalar(.string("three")))
    }

    func testForkAt() throws {
        let doc = Document()
        try doc.change { try $0.set("key1", to: .string("one")) }
        try doc.change { try $0.set("key2", to: .string("two")) }

        let heads = doc.heads

        try doc.change { try $0.set("key2", to: .string("three")) }

        let forked = try! doc.snapshot(at: heads).fork()

        XCTAssertEqual(try! forked.snapshot["key1"]!, .scalar(.string("one")))
        XCTAssertEqual(try! forked.snapshot["key2"]!, .scalar(.string("two")))
    }

    func testObjIdsStayEqualWhenAMergeMovesTheirActor() throws {
        // The fork's actor sorts before the document's, so merging it moves the document's actor
        // in its list of actors. An object made before the merge must keep an equal ID.
        let doc = Document()
        try doc.setActor(ActorID(data: Data(repeating: 0xFF, count: 16))!)
        let text = try doc.change { try $0.makeText("text") }.result

        let fork = doc.snapshot.fork()
        try fork.setActor(ActorID(data: Data(repeating: 0x00, count: 16))!)
        try fork.change { try $0.insert("hello", at: 0, in: text) }
        let patches = try doc.merge(fork.snapshot).patches()

        guard case let .text(textAfterMerge) = try doc.snapshot["text"] else {
            return XCTFail("Expected the text object")
        }
        XCTAssertEqual(textAfterMerge, text)
        XCTAssertEqual(textAfterMerge.hashValue, text.hashValue)
        XCTAssertEqual(Set([text, textAfterMerge]).count, 1)
        XCTAssertEqual(patches.map(\.action), [.insertText("hello", at: 0, marks: [:])])

        // The ID from before the merge still finds the object in both documents.
        XCTAssertEqual(try doc.snapshot.string(of: text), "hello")
        XCTAssertEqual(try fork.snapshot.string(of: text), "hello")
    }
}
