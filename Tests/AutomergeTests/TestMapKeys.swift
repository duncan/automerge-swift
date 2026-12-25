import Automerge
import XCTest

class MapKeysTests: XCTestCase {
    func testMapKeys() throws {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        try! doc.change { try $0.set("key2", to: .string("two")) }

        let keys = try doc.snapshot.keys()
        XCTAssertEqual(keys, ["key1", "key2"])
    }

    func testMapKeysAt() throws {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        try! doc.change { try $0.set("key2", to: .string("two")) }

        let heads = doc.heads

        try! doc.change { try $0.set("key3", to: .string("two")) }
        let keys = try doc.snapshot(at: heads).keys()
        XCTAssertEqual(keys, ["key1", "key2"])
    }
}
