import Automerge
import XCTest

class ValuesTestCase: XCTestCase {
    func testValues() {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        let list = try! doc.change { try $0.makeList("list") }.result

        XCTAssertEqual(
            try! doc.snapshot.entries().map(\.value), [.scalar(.string("one")), .list(list)]
        )
    }

    func testValuesAt() {
        let doc = Document()
        try! doc.change { try $0.set("key1", to: .string("one")) }
        let list = try! doc.change { try $0.makeList("list") }.result

        let heads = doc.heads

        try! doc.change { try $0.set("key2", to: .string("two")) }

        XCTAssertEqual(
            try! doc.snapshot(at: heads).entries().map(\.value),
            [.scalar(.string("one")), .list(list)]
        )
    }
}
