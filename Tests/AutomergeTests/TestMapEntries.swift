import Automerge
import XCTest

class MapEntriesTests: XCTestCase {
    func testMapEntries() {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        try! doc.change { try $0.set("key2", to: .uint(1)) }

        let result = try! doc.snapshot.entries()
        XCTAssert(
            result.elementsEqual(
                [("key1", .scalar(.string("one"))), ("key2", .scalar(.uint(1)))], by: ==
            )
        )
    }

    func testMapEntriesAt() {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        try! doc.change { try $0.set("key2", to: .uint(1)) }

        let heads = doc.heads

        try! doc.change { try $0.set("key3", to: .uint(1)) }

        let result = try! doc.snapshot(at: heads).entries()
        XCTAssert(
            result.elementsEqual(
                [("key1", .scalar(.string("one"))), ("key2", .scalar(.uint(1)))], by: ==
            )
        )
    }
}
