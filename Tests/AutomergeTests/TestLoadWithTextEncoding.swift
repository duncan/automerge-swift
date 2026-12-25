import Automerge
import XCTest

final class TestLoadWithTextEncoding: XCTestCase {
    let encodings: [TextEncoding] = [.unicodeScalar, .utf8, .utf16, .graphemeCluster]

    /// Creates a document whose text has characters of different widths in every encoding, and a mark over "Æbler".
    func makeDocument(_ encoding: TextEncoding) throws -> (Document, TextID) {
        let doc = Document(textEncoding: encoding)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("🇩🇰 Æbler. Pærer.", at: 0, in: text) }
        let start = try doc.snapshot.count(of: text) - width("Æbler. Pærer.", encoding)
        try doc.change { try $0.mark(start..<(start + width("Æbler", encoding)), name: "note", value: "n", expand: .none, in: text) }
        return (doc, text)
    }

    func width(_ string: String, _ encoding: TextEncoding) -> Int {
        switch encoding {
        case .utf8: return string.utf8.count
        case .utf16: return string.utf16.count
        case .unicodeScalar: return string.unicodeScalars.count
        case .graphemeCluster: return string.count
        }
    }

    func testLoadKeepsEachEncoding() throws {
        for encoding in encodings {
            let (doc, text) = try makeDocument(encoding)
            let loaded = try Document(doc.snapshot.save(), textEncoding: encoding)
            XCTAssertEqual(loaded.textEncoding, encoding)
            XCTAssertEqual(try loaded.snapshot.count(of: text), try doc.snapshot.count(of: text), "\(encoding)")
            XCTAssertEqual(try loaded.snapshot.marks(in: text), try doc.snapshot.marks(in: text), "\(encoding)")
        }
    }

    func testLoadedUTF16PositionsMatchNSString() throws {
        let (doc, text) = try makeDocument(.utf16)
        let loaded = try Document(doc.snapshot.save(), textEncoding: .utf16)
        let string = try NSString(string: loaded.snapshot.string(of: text))
        let mark = try XCTUnwrap(loaded.snapshot.marks(in: text).first { $0.name == "note" })
        let range = NSRange(mark.range)
        XCTAssertEqual(string.substring(with: range), "Æbler")

        // An edit at a UTF-16 position moves the mark by the inserted text's UTF-16 length.
        try loaded.change { try $0.insert("Røde ", at: mark.range.lowerBound, in: text) }
        let moved = try XCTUnwrap(loaded.snapshot.marks(in: text).first { $0.name == "note" })
        XCTAssertEqual(moved.range, mark.range.lowerBound + 5 ..< mark.range.upperBound + 5)
    }

    func testLoadWithoutEncodingUsesTheDefault() throws {
        let (doc, text) = try makeDocument(.utf16)
        let loaded = try Document(doc.snapshot.save())
        XCTAssertEqual(loaded.textEncoding, .unicodeScalar)
        // The flag is four UTF-16 code units but two Unicode scalars.
        XCTAssertEqual(try doc.snapshot.count(of: text) - loaded.snapshot.count(of: text), 2)
    }

    func testForksKeepTheEncoding() throws {
        for encoding in encodings {
            let (doc, text) = try makeDocument(encoding)
            let heads = doc.heads
            try doc.change { try $0.insert("🇸🇪 ", at: 0, in: text) }

            let fork = doc.snapshot.fork()
            XCTAssertEqual(fork.textEncoding, encoding)
            XCTAssertEqual(try fork.snapshot.count(of: text), try doc.snapshot.count(of: text), "\(encoding)")

            let forkAt = try doc.snapshot(at: heads).fork()
            XCTAssertEqual(forkAt.textEncoding, encoding)
            XCTAssertEqual(try forkAt.snapshot.marks(in: text), try doc.snapshot(at: heads).marks(in: text), "\(encoding)")
            XCTAssertEqual(forkAt.heads, heads)
            XCTAssertNotEqual(forkAt.actor, doc.actor)
        }
    }
}
