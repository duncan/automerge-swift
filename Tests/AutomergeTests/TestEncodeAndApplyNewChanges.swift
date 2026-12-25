import Automerge
import XCTest

class EncodeAndApplyNewChangesTestCase: XCTestCase {
    func testEncodeAndApplyChangesSince() {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        let doc2 = doc.snapshot.fork()

        let heads = doc.heads

        try! doc.change { try $0.set("key1", to: .string("two")) }

        let changes = try! doc.snapshot.encodedChanges(since: heads)
        try! doc2.apply(changes)
        XCTAssertEqual(try! doc2.snapshot["key1"]!, .scalar(.string("two")))
    }
}
