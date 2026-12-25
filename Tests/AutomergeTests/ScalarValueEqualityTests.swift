import Automerge
import Foundation
import XCTest

class ScalarValueEqualityTests: XCTestCase {
    let nans: [Double] = [.nan, -.nan, .signalingNaN, Double(bitPattern: 0x7FF8_0000_0000_0001)]

    func testNaNEqualsNaNWhateverItsSignOrPayload() {
        for nan in nans {
            let label = "NaN with bit pattern \(String(nan.bitPattern, radix: 16))"
            XCTAssertEqual(ScalarValue.double(nan), .double(nan), label)
            XCTAssertEqual(ScalarValue.double(nan), .double(.nan), label)
            XCTAssertEqual(ScalarValue.double(nan).hashValue, ScalarValue.double(.nan).hashValue, label)
            XCTAssertEqual(Value.scalar(.double(nan)), .scalar(.double(.nan)), label)
        }
    }

    func testNaNDoesNotEqualNumbersAndOtherDoublesCompareAsDoubleDoes() {
        XCTAssertNotEqual(ScalarValue.double(.nan), .double(0))
        XCTAssertNotEqual(ScalarValue.double(.nan), .double(.infinity))
        XCTAssertEqual(ScalarValue.double(-0.0), .double(0.0))
        XCTAssertEqual(ScalarValue.double(-0.0).hashValue, ScalarValue.double(0.0).hashValue)
        XCTAssertNotEqual(ScalarValue.double(1.5), .double(1.25))
    }

    func testValuesOfDifferentTypesAreNeverEqual() {
        let values: [ScalarValue] = [
            .bytes(Data()), .string(""), .uint(0), .int(0), .double(0), .counter(0),
            .timestamp(Date(timeIntervalSince1970: 0)), .bool(false), .unknown(typeCode: 0, data: Data()), .null,
        ]
        for (i, lhs) in values.enumerated() {
            for (j, rhs) in values.enumerated() {
                XCTAssertEqual(lhs == rhs, i == j, "\(lhs) vs \(rhs)")
            }
        }
        XCTAssertEqual(Set(values).count, values.count)
    }

    func testSetOfValuesFindsANaNItContains() throws {
        let doc = Document()
        try doc.change { try $0.set("value", to: .double(.nan)) }
        let values = try Set(doc.snapshot.candidates("value").map(\.value))
        XCTAssertTrue(values.contains(.scalar(.double(.nan))))
    }

    func testDocumentHoldingNaNHasContentsEquivalentToItsFork() throws {
        let doc = Document()
        try doc.change { try $0.set("value", to: .double(.nan)) }
        XCTAssertEqual(try doc.snapshot.contents(), try doc.snapshot.fork().snapshot.contents())
        XCTAssertEqual(try doc.snapshot.contents(), try Document(doc.snapshot.save()).snapshot.contents())
    }
}
