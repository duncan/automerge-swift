@testable import Automerge
import XCTest

class BlockElementIDsTestCase: XCTestCase {
    func testABlockMarkerIsOneElement() throws {
        for encoding in [TextEncoding.utf8, .utf16, .unicodeScalar] {
            let doc = Document(textEncoding: encoding)
            let text = try doc.change { try $0.makeText("text") }.result
            try doc.change { try $0.insert("ab", at: 0, in: text) }
            _ = try doc.change { try $0.insertBlock(at: 1, in: text) }.result
            let length = try doc.snapshot.count(of: text)

            let ids = try doc.snapshot.elementIDs(0 ..< length, in: text)
            XCTAssertEqual(ids.count, 3, "\(encoding)")
            // The marker counts as the object replacement character does in the encoding, as the core counts it.
            XCTAssertEqual(try ids.map { try doc.snapshot.position(of: $0, in: text) }, [0, 1, length - 1], "\(encoding)")

            try doc.change { try $0.removeBlock(at: 1, from: text) }
            XCTAssertNil(try doc.snapshot.position(of: ids[1], in: text), "\(encoding)")
            XCTAssertEqual(try doc.snapshot.position(of: ids[2], in: text), 1, "\(encoding)")
        }
    }
}
