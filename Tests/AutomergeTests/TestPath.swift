import Automerge
import XCTest

class PathTestCase: XCTestCase {
    func testPath() {
        let doc = Document()
        let list = try! doc.change { try $0.makeList("list") }.result
        let nestedMap = try! doc.change { try $0.insertMap(at: 0, in: list) }.result
        let path = try! doc.snapshot.path(to: nestedMap)
        XCTAssertEqual(
            path.map(\.prop),
            [.key("list"), .index(0)]
        )
        XCTAssertEqual(path.map(\.object), [AnyObjectID(MapID.root), AnyObjectID(list)])
    }
}
