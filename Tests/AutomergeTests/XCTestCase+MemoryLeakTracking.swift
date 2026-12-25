import XCTest

extension XCTestCase {
    func trackForMemoryLeak(
        instance: AnyObject,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        nonisolated(unsafe) weak let instance = instance
        addTeardownBlock {
            XCTAssertNil(
                instance,
                "potential memory leak on \(String(describing: instance))",
                file: file,
                line: line
            )
        }
    }
}
