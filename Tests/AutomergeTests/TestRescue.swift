import Automerge
import Foundation
import XCTest

class RescueTestCase: XCTestCase {
    /// automerge's `broken_zero_width_mark.automerge` fixture: a document with a zero-width mark whose end
    /// comes before its beginning, which older versions of automerge wrote and 0.12.0 refuses to load.
    static let brokenMark = Data([
        0x85, 0x6f, 0x4a, 0x83, 0x86, 0x23, 0x30, 0x9a, 0x00, 0xc4, 0x01, 0x02,
        0x01, 0x00, 0x01, 0x01, 0x01, 0xde, 0x96, 0x1f, 0x4f, 0x79, 0x2d, 0x90,
        0x7f, 0x0b, 0xd9, 0xf5, 0x71, 0x4f, 0xe1, 0x33, 0x1f, 0x08, 0x2f, 0x59,
        0xd3, 0x99, 0x2a, 0x4d, 0x69, 0x32, 0x2a, 0x2b, 0x64, 0xd5, 0x61, 0xf5,
        0xe7, 0x07, 0x01, 0x04, 0x03, 0x05, 0x13, 0x05, 0x23, 0x02, 0x40, 0x04,
        0x43, 0x04, 0x56, 0x02, 0x0e, 0x01, 0x06, 0x02, 0x06, 0x11, 0x04, 0x13,
        0x08, 0x15, 0x0b, 0x21, 0x06, 0x23, 0x08, 0x34, 0x02, 0x42, 0x06, 0x56,
        0x06, 0x57, 0x04, 0x80, 0x01, 0x02, 0x94, 0x01, 0x03, 0xa5, 0x01, 0x0c,
        0x02, 0x00, 0x02, 0x01, 0x02, 0x01, 0x7e, 0x7f, 0x01, 0x7c, 0x01, 0x02,
        0x01, 0x04, 0x04, 0x00, 0x7f, 0x00, 0x03, 0x01, 0x7f, 0x00, 0x02, 0x01,
        0x04, 0x07, 0x00, 0x02, 0x02, 0x00, 0x04, 0x01, 0x00, 0x02, 0x02, 0x01,
        0x04, 0x04, 0x00, 0x05, 0x03, 0x01, 0x00, 0x02, 0x03, 0x00, 0x7f, 0x05,
        0x02, 0x01, 0x7e, 0x02, 0x6f, 0x31, 0x04, 0x74, 0x65, 0x78, 0x74, 0x00,
        0x06, 0x7f, 0x01, 0x03, 0x00, 0x04, 0x01, 0x7b, 0x04, 0x7d, 0x02, 0x7f,
        0x03, 0x03, 0x01, 0x02, 0x06, 0x02, 0x04, 0x02, 0x07, 0x04, 0x01, 0x03,
        0x00, 0x7f, 0x02, 0x04, 0x16, 0x74, 0x73, 0x78, 0x73, 0x08, 0x00, 0x02,
        0x01, 0x05, 0x00, 0x03, 0x7f, 0x06, 0x69, 0x74, 0x61, 0x6c, 0x69, 0x63,
        0x00, 0x04, 0x03
    ])

    func testADocumentWithABrokenMarkFailsToLoadButCanBeRescued() throws {
        XCTAssertThrowsError(try Document(Self.brokenMark)) { XCTAssert($0 is AutomergeError, "\($0)") }

        // The contents the Rust `rescue` test expects for this fixture.
        let doc = try Document.rescue(Self.brokenMark)
        XCTAssertEqual(try doc.snapshot.keys(), ["o1", "text"])
        guard case let .text(o1) = try doc.snapshot["o1"],
              case let .text(text) = try doc.snapshot["text"]
        else {
            return XCTFail("Expected text objects at `o1` and `text`")
        }
        XCTAssertEqual(try doc.snapshot.string(of: o1), "tsxs")
        XCTAssertEqual(try doc.snapshot.string(of: text), "")
    }

    func testARescuedDocumentHasOneChangeAndANewActor() throws {
        let doc = try Document.rescue(Self.brokenMark)
        let history = try doc.snapshot.changes().map(\.hash)
        XCTAssertEqual(history.count, 1)
        let change = try XCTUnwrap(history.first.flatMap { doc.change(with: $0) })
        XCTAssertEqual(change.message, "Rescued from a document that failed to load")
        XCTAssertEqual(change.deps, [])
        XCTAssertEqual(change.actorID, doc.actor)
    }

    func testARescuedDocumentSavesReloadsAndSyncsLikeAnyOther() throws {
        let doc = try Document.rescue(Self.brokenMark)
        try doc.change { try $0.set("added", to: .bool(true)) }

        let reloaded = try Document(doc.snapshot.save())
        XCTAssertEqual(try reloaded.snapshot.keys(), ["added", "o1", "text"])
        XCTAssertEqual(try reloaded.snapshot["added"], .scalar(.bool(true)))
        XCTAssertEqual(reloaded.heads, doc.heads)

        let peer = Document()
        let (docState, peerState) = (SyncState(), SyncState())
        for _ in 0 ..< 10 {
            var quiet = true
            if let message = doc.syncMessage(for: docState) {
                quiet = false
                try peer.receiveSyncMessage(message, from: peerState)
            }
            if let message = peer.syncMessage(for: peerState) {
                quiet = false
                try doc.receiveSyncMessage(message, from: docState)
            }
            if quiet { break }
        }
        XCTAssertEqual(peer.heads, doc.heads)
        XCTAssertEqual(try peer.snapshot.keys(), ["added", "o1", "text"])
        guard case let .text(o1) = try peer.snapshot["o1"] else {
            return XCTFail("Expected a text object at `o1`")
        }
        XCTAssertEqual(try peer.snapshot.string(of: o1), "tsxs")
    }

    func testRescuingAValidDocumentKeepsItsVisibleContentsWithoutMarks() throws {
        let original = Document()
        let text = try original.change { try $0.makeText("text") }.result
        try original.change { try $0.insert("Hello marks", at: 0, in: text) }
        try original.change { try $0.mark(0..<5, name: "bold", value: .bool(true), expand: .none, in: text) }
        let list = try original.change { try $0.makeList("list") }.result
        try original.change { try $0.insert(.int(1), at: 0, in: list) }
        try original.change { try $0.insert(.string("two"), at: 1, in: list) }
        let map = try original.change { try $0.makeMap("map") }.result
        try original.change { try $0.set("key", to: .double(3.5), in: map) }
        try original.change { try $0.set("counter", to: .counter(4)) }

        let rescued = try Document.rescue(original.snapshot.save())
        XCTAssertEqual(try rescued.snapshot.keys(), ["counter", "list", "map", "text"])
        XCTAssertEqual(try rescued.snapshot["counter"], .scalar(.counter(4)))
        guard case let .text(rescuedText) = try rescued.snapshot["text"],
              case let .list(rescuedList) = try rescued.snapshot["list"],
              case let .map(rescuedMap) = try rescued.snapshot["map"]
        else {
            return XCTFail("Expected text, list and map objects")
        }
        XCTAssertEqual(try rescued.snapshot.string(of: rescuedText), "Hello marks")
        XCTAssertEqual(try rescued.snapshot.marks(in: rescuedText), [])
        XCTAssertEqual(try rescued.snapshot.values(in: rescuedList), [.scalar(.int(1)), .scalar(.string("two"))])
        XCTAssertEqual(try rescued.snapshot["key", in: rescuedMap], .scalar(.double(3.5)))
    }

    func testARescuedDocumentUsesTheTextEncodingYouChoose() throws {
        let rescued = try Document.rescue(Self.brokenMark)
        XCTAssertEqual(rescued.textEncoding, .unicodeScalar)

        let original = Document(textEncoding: .utf16)
        let text = try original.change { try $0.makeText("text") }.result
        try original.change { try $0.insert("🇩🇰 Æbler", at: 0, in: text) }
        for encoding: TextEncoding in [.unicodeScalar, .utf8, .utf16, .graphemeCluster] {
            let rescued = try Document.rescue(original.snapshot.save(), textEncoding: encoding)
            XCTAssertEqual(rescued.textEncoding, encoding)
            guard case let .text(rescuedText) = try rescued.snapshot["text"] else {
                return XCTFail("Expected a text object")
            }
            XCTAssertEqual(try rescued.snapshot.string(of: rescuedText), "🇩🇰 Æbler")
            let flagWidth = switch encoding {
            case .unicodeScalar: 2
            case .utf8: 8
            case .utf16: 4
            case .graphemeCluster: 1
            }
            try rescued.change { try $0.insert("!", at: flagWidth, in: rescuedText) }
            XCTAssertEqual(try rescued.snapshot.string(of: rescuedText), "🇩🇰! Æbler", "\(encoding)")
        }
    }

    func testRescuingDataThatIsNotADocumentThrows() {
        for data in [
            Data([0x00]),
            Data("not an automerge document".utf8),
            Data([0x85, 0x6F, 0x4A, 0x83, 0xFF, 0xFF, 0xFF, 0xFF]),
        ] {
            XCTAssertThrowsError(try Document.rescue(data), "\(Array(data))") { XCTAssert($0 is AutomergeError, "\($0)") }
        }
    }

    func testRescuingNoDataGivesAnEmptyDocument() throws {
        let doc = try Document.rescue(Data())
        XCTAssertEqual(try doc.snapshot.keys(), [])
        XCTAssertEqual(try doc.snapshot.changes().map(\.hash), [])
    }
}
