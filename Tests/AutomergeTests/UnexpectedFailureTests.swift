@testable import Automerge
import Foundation
import XCTest

/// When the Rust library panics during a throwing call, UniFFI reports it with its own error type,
/// which isn't public. These check that such an error reaches callers as `AutomergeError`. No call is known to panic, so an unknown error stands in for UniFFI's.
class UnexpectedFailureTests: XCTestCase {
    struct StandIn: Error, CustomStringConvertible {
        var description: String { "rustPanic(\"simulated\")" }
    }

    func testAnUnexpectedFailureThrowsAnAutomergeErrorThatSaysSo() {
        XCTAssertThrowsError(try engine { () throws -> Void in throw StandIn() }) { error in
            guard case let .unexpected(message)? = error as? AutomergeError else {
                return XCTFail("expected AutomergeError.unexpected, got \(error)")
            }
            XCTAssertTrue(message.contains("rustPanic(\"simulated\")"), message)
            XCTAssertTrue(error.localizedDescription.contains("unexpectedly"), error.localizedDescription)
        }
    }

    func testKnownErrorsKeepTheirOwnCases() throws {
        let doc = Document()
        XCTAssertThrowsError(try Document(Data([0x00]))) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
        XCTAssertThrowsError(try SyncState(bytes: Data([0x00]))) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
        XCTAssertThrowsError(try doc.receiveSyncMessage(Data([0x42, 0x00]), from: SyncState())) { error in
            XCTAssertTrue(error is AutomergeError, "expected AutomergeError, got \(error)")
        }
    }
}
