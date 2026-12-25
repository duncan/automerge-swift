import Automerge
import XCTest

class CrudTests: XCTestCase {
    func testCreateAndPutGetInRoot() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value")) }
        XCTAssertEqual(try! doc.snapshot["key"]!, .scalar(.string("value")))
    }

    func testMapCrud() {
        let doc = Document()
        let map = try! doc.change { try $0.makeMap("map") }.result
        try! doc.change { try $0.set("nested", to: .string("nested"), in: map) }
        XCTAssertEqual(try! doc.snapshot["nested", in: map]!, .scalar(.string("nested")))

        try! doc.change { try $0.remove("nested", from: map) }
        XCTAssertEqual(try! doc.snapshot["nested", in: map], nil)
    }

    func testTextCrud() {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try! doc.change { try $0.insert("hello world!", at: 0, in: text) }
        XCTAssertEqual(try! doc.snapshot.string(of: text), "hello world!")
    }

    func testListCrud() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.string("elem1"), at: 0, in: list) }
        XCTAssertEqual(try! doc.snapshot[0, in: list]!, .scalar(.string("elem1")))

        let nested = try! doc.change { try $0.insertMap(at: 1, in: list) }.result
        try! doc.change { try $0.set("nested", to: .string("nested"), in: nested) }
        XCTAssertEqual(try! doc.snapshot["nested", in: nested], .scalar(.string("nested")))

        try! doc.change { try $0.remove(at: 1, from: list) }
        XCTAssertEqual(try! doc.snapshot[1, in: list], nil)
    }
}
