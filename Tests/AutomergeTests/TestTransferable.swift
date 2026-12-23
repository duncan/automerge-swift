#if canImport(CoreTransferable)
import Automerge
import CoreTransferable
import XCTest

class TransferableTests: XCTestCase {
    func testImportingADocument() async throws {
        guard #available(macOS 15.2, iOS 18.2, visionOS 2.2, *) else { throw XCTSkip("Needs init(importing:contentType:)") }
        let doc = Document()
        try doc.put(obj: ObjId.ROOT, key: "title", value: .String("Hello"))

        let imported = try await Document(importing: doc.save(), contentType: .automerge)

        XCTAssertEqual(try imported.get(obj: ObjId.ROOT, key: "title"), .Scalar(.String("Hello")))
    }

    func testImportingDataThatIsNotADocumentThrows() async throws {
        guard #available(macOS 15.2, iOS 18.2, visionOS 2.2, *) else { throw XCTSkip("Needs init(importing:contentType:)") }
        do {
            _ = try await Document(importing: Data("not a document".utf8), contentType: .automerge)
            XCTFail("expected the import to throw")
        } catch {}
    }
}
#endif
