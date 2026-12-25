import Automerge
import XCTest

class IncrementTestCase: XCTestCase {
    func testIncrementInMap() {
        let doc = Document()
        try! doc.change { try $0.set("counter", to: .counter(1)) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.increment("counter", by: 1) }

        try! doc.change { try $0.increment("counter", by: 3) }

        try! doc.merge(doc2.snapshot)

        XCTAssertEqual(try! doc.snapshot["counter"]!, .scalar(.counter(5)))
    }

    func testIncrementInList() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.counter(1), at: 0, in: list) }

        let doc2 = doc.snapshot.fork()
        try! doc2.change { try $0.increment(at: 0, by: 1, in: list) }

        try! doc.change { try $0.increment(at: 0, by: 3, in: list) }

        try! doc.merge(doc2.snapshot)

        XCTAssertEqual(try! doc.snapshot[0, in: list]!, .scalar(.counter(5)))
    }
}
