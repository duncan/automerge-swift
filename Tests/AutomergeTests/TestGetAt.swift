import Automerge
import XCTest

class GetAtTests: XCTestCase {
    func testGetAtInMap() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("one")) }

        let heads = doc.heads

        try! doc.change { try $0.set("key", to: .string("two")) }

        let result = try! doc.snapshot(at: heads)["key"]
        XCTAssertEqual(result!, .scalar(.string("one")))
    }

    func testGetAtInList() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result

        try! doc.change { try $0.insert(.string("one"), at: 0, in: list) }

        let heads = doc.heads

        try! doc.change { try $0.set(at: 0, to: .string("two"), in: list) }

        let result = try! doc.snapshot(at: heads)[0, in: list]
        XCTAssertEqual(result!, .scalar(.string("one")))
    }
}
