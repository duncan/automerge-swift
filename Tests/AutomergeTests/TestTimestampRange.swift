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
        let list = try doc.change { try $0.makeList("list") }.result
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello", at: 0, in: text) }
        let heads = doc.heads

        for date in unstorable {
            let value = ScalarValue.timestamp(date)
            let writes: [() throws -> Void] = [
                { try doc.change { try $0.set("date", to: .scalar(value)) } },
                { try doc.change { try $0.insert(.scalar(value), at: 0, in: list) } },
                { try doc.change { try $0.replace(0..<0, with: [.int(1), value], in: list) } },
                { try doc.change { try $0.mark(0..<2, "date", value, expand: .none, in: text) } },
                { _ = try doc.change { try $0.insertBlock(["dates": .list([.scalar(value)])], at: 0, in: text) } },
                { try doc.change { try $0.update(text, to: [.text("bye", marks: ["date": value])]) } },
            ]
            for write in writes {
                XCTAssertThrowsError(try write()) { error in
                    XCTAssertTrue(error is AutomergeError)
                    XCTAssertTrue(error.localizedDescription.contains("date"), error.localizedDescription)
                }
            }
        }
        XCTAssertEqual(doc.heads, heads)
    }

    func testACommitTimestampThatDoesNotFitIsLeftOut() throws {
        for date in [1e20, -1e20, .infinity, -.infinity, .nan].map(Date.init(timeIntervalSince1970:)) {
            let doc = Document()
            let none = Date(timeIntervalSince1970: 0)

            let empty = doc.addEmptyChange(at: date)
            XCTAssertEqual(try empty.snapshot.changes().last?.timestamp, none)

            let edited = try doc.change(at: date) { try $0.set("a", to: 1) }.change
            XCTAssertEqual(try edited.snapshot.changes().last?.timestamp, none)

            var transaction = doc.begin()
            try transaction.set("a", to: 2)
            let committed = transaction.commit(at: date)
            XCTAssertEqual(try committed.snapshot.changes().last?.timestamp, none)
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
            try doc.change { try $0.set("date", to: .timestamp(date)) }
            XCTAssertEqual(try doc.snapshot["date"], .scalar(.timestamp(date)))
        }
    }
}
