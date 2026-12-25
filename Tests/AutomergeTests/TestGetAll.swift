import Automerge
import XCTest

class GetAllTestCase: XCTestCase {
    func testGetAllInMap() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value1")) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.set("key", to: .string("value2")) }
        try! doc.change { try $0.set("key", to: .string("value3")) }

        try! doc.merge(doc2.snapshot)

        let values = try! Set(doc.snapshot.candidates("key").map(\.value))
        XCTAssertEqual(values, Set([.scalar(.string("value2")), .scalar(.string("value3"))]))
    }

    func testGetAllInList() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.string("value1"), at: 0, in: list) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.set(at: 0, to: .string("value2"), in: list) }
        try! doc.change { try $0.set(at: 0, to: .string("value3"), in: list) }

        try! doc.merge(doc2.snapshot)

        let values = try! Set(doc.snapshot.candidates(at: 0, in: list).map(\.value))
        XCTAssertEqual(values, Set([.scalar(.string("value2")), .scalar(.string("value3"))]))
    }

    func testGetAllAtInMap() {
        let doc = Document()
        try! doc.change { try $0.set("key", to: .string("value1")) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.set("key", to: .string("value2")) }
        try! doc.change { try $0.set("key", to: .string("value3")) }

        try! doc.merge(doc2.snapshot)

        let heads = doc.heads

        try! doc.change { try $0.set("key", to: .string("value4")) }

        let values = try! Set(doc.snapshot(at: heads).candidates("key").map(\.value))
        XCTAssertEqual(values, Set([.scalar(.string("value2")), .scalar(.string("value3"))]))
    }

    func testGetAllAtInList() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.string("value1"), at: 0, in: list) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.set(at: 0, to: .string("value2"), in: list) }
        try! doc.change { try $0.set(at: 0, to: .string("value3"), in: list) }

        try! doc.merge(doc2.snapshot)

        let heads = doc.heads

        try! doc.change { try $0.set(at: 0, to: .string("value4"), in: list) }

        let values = try! Set(doc.snapshot(at: heads).candidates(at: 0, in: list).map(\.value))
        XCTAssertEqual(values, Set([.scalar(.string("value2")), .scalar(.string("value3"))]))
    }
}
