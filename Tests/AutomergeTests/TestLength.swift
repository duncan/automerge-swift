import Automerge
import XCTest

class LengthTestCase: XCTestCase {
    func testLength() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.string("one"), at: 0, in: list) }
        try! doc.change { try $0.insert(.string("two"), at: 1, in: list) }

        XCTAssertEqual(try doc.snapshot.count(of: list), 2)
    }

    func testLengthAt() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.string("one"), at: 0, in: list) }
        try! doc.change { try $0.insert(.string("two"), at: 1, in: list) }

        let heads = doc.heads

        try! doc.change { try $0.insert(.string("three"), at: 2, in: list) }

        XCTAssertEqual(try doc.snapshot(at: heads).count(of: list), 2)
    }
}
