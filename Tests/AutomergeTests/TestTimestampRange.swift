@testable import Automerge
import XCTest

class TimestampRangeTests: XCTestCase {
    private let unstorable: [Date] = [
        Date(timeIntervalSince1970: 1e17),
        Date(timeIntervalSince1970: -1e17),
        Date(timeIntervalSince1970: .infinity),
        Date(timeIntervalSince1970: .nan),
    ]

    func testWritingADateThatDoesNotFitThrows() throws {
        let doc = Document()
        let list = try doc.putObject(obj: ObjId.ROOT, key: "list", ty: .List)
        let text = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
        try doc.spliceText(obj: text, start: 0, delete: 0, value: "hello")
        let heads = doc.heads()

        for date in unstorable {
            let value = ScalarValue.Timestamp(date)
            let writes: [() throws -> Void] = [
                { try doc.put(obj: ObjId.ROOT, key: "date", value: value) },
                { try doc.insert(obj: list, index: 0, value: value) },
                { try doc.splice(obj: list, start: 0, delete: 0, values: [.Int(1), value]) },
                { try doc.mark(obj: text, start: 0, end: 2, expand: .none, name: "date", value: value) },
                { try doc.splitBlock(obj: text, index: 0, block: ["dates": .array([.scalar(value)])]) },
                { try doc.updateSpans(obj: text, spans: [.text("bye", marks: ["date": value])]) },
            ]
            for write in writes {
                XCTAssertThrowsError(try write()) { error in
                    XCTAssertTrue(error is DocError)
                    XCTAssertTrue(error.localizedDescription.contains("date"), error.localizedDescription)
                }
            }
        }
        XCTAssertEqual(doc.heads(), heads)
    }

    func testACommitTimestampThatDoesNotFitIsLeftOut() throws {
        for date in [1e20, -1e20, .infinity, -.infinity, .nan].map(Date.init(timeIntervalSince1970:)) {
            let doc = Document()
            let none = Date(timeIntervalSince1970: 0)

            let empty = doc.emptyChange(timestamp: date)
            XCTAssertEqual(doc.change(hash: empty)?.timestamp, none)

            try doc.put(obj: ObjId.ROOT, key: "a", value: .Int(1))
            doc.commitWith(timestamp: date)
            XCTAssertEqual(doc.lastLocalChange()?.timestamp, none)

            let edited = try doc.change(at: doc.heads(), timestamp: date) {
                try $0.put(obj: ObjId.ROOT, key: "a", value: .Int(2))
            }
            XCTAssertEqual(try doc.change(hash: XCTUnwrap(edited.first))?.timestamp, none)
        }
    }

    func testReadingAndWritingADateBackKeepsItsMilliseconds() throws {
        // Date counts from 2001, so many of these milliseconds become slightly less than a whole number.
        for milliseconds in Array(9_155_368_000 ..< 9_155_369_000) + Array(-631_152_001_000 ..< -631_152_000_000) {
            let stored = ScalarValue.fromFfi(value: .timestamp(value: Int64(milliseconds)))
            XCTAssertEqual(try stored.toFfi(), .timestamp(value: Int64(milliseconds)))
        }
    }

    func testDistantDatesRoundTrip() throws {
        let doc = Document()
        for date in [Date.distantPast, .distantFuture] {
            try doc.put(obj: ObjId.ROOT, key: "date", value: .Timestamp(date))
            XCTAssertEqual(try doc.get(obj: ObjId.ROOT, key: "date"), .Scalar(.Timestamp(date)))
        }
    }
}
