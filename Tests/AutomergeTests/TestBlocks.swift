@testable import Automerge
import XCTest

private func blockValue(_ type: String) -> [String: AutomergeValue] {
    ["type": .scalar(.string(type)), "parents": .list([]), "attrs": .map([:])]
}

/// Asserts that an expression throws the document error for the wrong object type.
private func assertThrowsWrongObjectType<T>(
    _ expression: @autoclosure () throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
        guard let docError = error as? AutomergeError, docError == .wrongObjectType else {
            return XCTFail("Expected WrongObjectType, got \(error)", file: file, line: line)
        }
    }
}

class BlocksTestCase: XCTestCase {
    let paragraph = blockValue("paragraph")

    func testSplitBlockInsertsAMarker() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("🐻🐻🐻bbbccc", at: 0, in: text) }
        let block = try doc.change { try $0.insertBlock(at: 6, in: text) }.result
        try doc.change { try $0.set("type", to: .string("li"), in: block) }

        XCTAssertEqual(try doc.snapshot.string(of: text), "🐻🐻🐻bbb\u{FFFC}ccc")
        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("🐻🐻🐻bbb", marks: [:]),
            .block(["type": .scalar(.string("li"))]),
            .text("ccc", marks: [:]),
        ])
    }

    func testSplitBlockWithContents() throws {
        // Matches "can split a block" in automerge-wasm's blocks tests.
        let doc = Document()
        let text = try doc.change { try $0.makeText("list") }.result
        try doc.change { try $0.insert("🐻🐻🐻bbbccc", at: 0, in: text) }
        try doc.change { try $0.insertBlock([
            "type": .scalar(.string("li")),
            "parents": .list([.scalar(.string("ul"))]),
            "attrs": .map(["kind": .scalar(.string("todo")), "caption": .text("A caption")]),
        ], at: 6, in: text) }

        let expected: [String: AutomergeValue] = [
            "type": .scalar(.string("li")),
            "parents": .list([.scalar(.string("ul"))]),
            "attrs": .map(["kind": .scalar(.string("todo")), "caption": .text("A caption")]),
        ]
        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("🐻🐻🐻bbb", marks: [:]),
            .block(expected),
            .text("ccc", marks: [:]),
        ])
        XCTAssertEqual(try doc.snapshot.block(at: 6, in: text), expected)

        // Text within a block is an Automerge text object, which can be edited in place.
        guard case let .map(block) = try doc.snapshot[6, in: text],
              case let .map(attrs) = try doc.snapshot["attrs", in: block],
              case let .text(caption) = try doc.snapshot["caption", in: attrs]
        else {
            return XCTFail("Expected a caption text object in the block's attrs")
        }
        try doc.change { try $0.insert(", edited", at: 9, in: caption) }
        XCTAssertEqual(try doc.snapshot.string(of: caption), "A caption, edited")
    }

    func testBlockReturnsNilForText() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }
        XCTAssertNil(try doc.snapshot.block(at: 1, in: text))
    }

    func testJoinBlock() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("🐻🐻🐻bbbccc", at: 0, in: text) }
        try doc.change { try $0.insertBlock(paragraph, at: 6, in: text) }
        try doc.change { try $0.removeBlock(at: 6, from: text) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "🐻🐻🐻bbbccc")
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("🐻🐻🐻bbbccc", marks: [:])])
    }

    func testRemovingAndReplacingBlocksRejectCharacters() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("abc", at: 0, in: text) }
        assertThrowsWrongObjectType(try doc.change { try $0.removeBlock(at: 1, from: text) })
        assertThrowsWrongObjectType(try doc.change { try $0.replaceBlock(at: 1, with: paragraph, in: text) })
        XCTAssertEqual(try doc.snapshot.string(of: text), "abc")
    }

    func testUpdateBlock() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insertBlock(paragraph, at: 0, in: text) }
        try doc.change { try $0.insert("Title", at: 1, in: text) }
        let heading: [String: AutomergeValue] = [
            "type": .scalar(.string("heading")),
            "parents": .list([]),
            "attrs": .map(["level": .scalar(.int(1))]),
        ]
        try doc.change { try $0.replaceBlock(at: 0, with: heading, in: text) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.block(heading), .text("Title", marks: [:])])
    }

    func testSpansSplitTextWhereMarksChange() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insertBlock(paragraph, at: 0, in: text) }
        try doc.change { try $0.insert("Hello world", at: 1, in: text) }
        try doc.change { try $0.mark(4..<9, name: "bold", value: .bool(true), expand: .after, in: text) }
        // Splitting inside the mark leaves it covering the text on both sides of the new marker.
        try doc.change { try $0.insertBlock(paragraph, at: 6, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .block(paragraph),
            .text("Hel", marks: [:]),
            .text("lo", marks: ["bold": .bool(true)]),
            .block(paragraph),
            .text(" wo", marks: ["bold": .bool(true)]),
            .text("rld", marks: [:]),
        ])
    }

    func testSpansAndBlockAtHeads() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insertBlock(paragraph, at: 0, in: text) }
        try doc.change { try $0.insert("first", at: 1, in: text) }
        let heads = doc.heads

        let block = try doc.change { try $0.insertBlock(at: 6, in: text) }.result
        try doc.change { try $0.set("type", to: .string("heading"), in: block) }
        try doc.change { try $0.removeBlock(at: 0, from: text) }

        XCTAssertEqual(
            try doc.snapshot.spans(in: text),
            [.text("first", marks: [:]), .block(["type": .scalar(.string("heading"))])]
        )
        XCTAssertEqual(try doc.snapshot(at: heads).spans(in: text), [.block(paragraph), .text("first", marks: [:])])
        XCTAssertNil(try doc.snapshot.block(at: 0, in: text))
        XCTAssertEqual(try doc.snapshot(at: heads).block(at: 0, in: text), paragraph)
    }

    func testPositionsFollowTheTextEncoding() throws {
        let doc = Document(textEncoding: .utf16)
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("🐻bbb", at: 0, in: text) }
        // In UTF-16 code units the bear is two positions, so "bbb" starts at 2.
        try doc.change { try $0.insertBlock(paragraph, at: 2, in: text) }
        XCTAssertEqual(
            try doc.snapshot.spans(in: text),
            [.text("🐻", marks: [:]), .block(paragraph), .text("bbb", marks: [:])]
        )
        XCTAssertEqual(try doc.snapshot.block(at: 2, in: text), paragraph)
        try doc.change { try $0.removeBlock(at: 2, from: text) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "🐻bbb")
    }

    func testConcurrentSplitAndJoinConverge() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insertBlock(paragraph, at: 0, in: text) }
        try doc.change { try $0.insert("Hello", at: 1, in: text) }
        try doc.change { try $0.insertBlock(paragraph, at: 6, in: text) }
        try doc.change { try $0.insert("world", at: 7, in: text) }
        let fork = doc.snapshot.fork()

        try doc.change { try $0.insertBlock(paragraph, at: 4, in: text) }
        try fork.change { try $0.removeBlock(at: 6, from: text) }
        try doc.merge(fork.snapshot)
        try fork.merge(doc.snapshot)

        let expected: [Span] = [
            .block(paragraph), .text("Hel", marks: [:]),
            .block(paragraph), .text("loworld", marks: [:]),
        ]
        XCTAssertEqual(try doc.snapshot.spans(in: text), expected)
        XCTAssertEqual(try fork.snapshot.spans(in: text), expected)
    }

    func testConcurrentUpdateBlockKeepsBothMarkers() throws {
        // replaceBlock replaces the marker, as in Automerge's JavaScript library, so two concurrent updates leave
        // two markers. Writing to the block's map in place merges instead.
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insertBlock(paragraph, at: 0, in: text) }
        try doc.change { try $0.insert("Title", at: 1, in: text) }
        let fork = doc.snapshot.fork()

        try doc.change { try $0.replaceBlock(at: 0, with: blockValue("heading"), in: text) }
        try fork.change { try $0.replaceBlock(at: 0, with: blockValue("quote"), in: text) }
        try doc.merge(fork.snapshot)

        let spans = try doc.snapshot.spans(in: text)
        XCTAssertEqual(spans.filter { if case .block = $0 { true } else { false } }.count, 2)
        XCTAssertEqual(spans.last, .text("Title", marks: [:]))
    }

    func testRemoteBlockArrivesAsAnObjectInsertPatch() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("ab", at: 0, in: text) }
        let fork = doc.snapshot.fork()
        try fork.change { try $0.insertBlock(["type": .scalar(.string("paragraph"))], at: 1, in: text) }

        let patches = try doc.merge(fork.snapshot).patches()
        XCTAssertTrue(patches.contains {
            if case let .insert(values, at: 1) = $0.action, case .map = values.first {
                return true
            }
            return false
        })
        XCTAssertEqual(try doc.snapshot.spans(in: text), try fork.snapshot.spans(in: text))
    }
}
