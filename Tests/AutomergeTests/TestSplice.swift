import Automerge
import XCTest

class SpliceTestCase: XCTestCase {
    func testSplice() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        try! doc.change { try $0.insert(.uint(1), at: 0, in: list) }
        try! doc.change { try $0.insert(.uint(2), at: 1, in: list) }
        try! doc.change { try $0.insert(.uint(3), at: 2, in: list) }
        try! doc.change { try $0.replace(1..<2, with: [.uint(4), .uint(5)], in: list) }

        var result: [Value] = []
        for i in 0 ... 3 {
            result.append(try! doc.snapshot[i, in: list]!)
        }
        XCTAssertEqual(
            result, [.scalar(.uint(1)), .scalar(.uint(4)), .scalar(.uint(5)), .scalar(.uint(3))]
        )
    }
}
