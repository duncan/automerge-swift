@testable import Automerge
import XCTest

private let bold: [String: ScalarValue] = ["bold": .bool(true)]

class RichTextUpdatesTestCase: XCTestCase {
    private func textDocument(_ contents: String = "") throws -> (Document, TextID) {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert(contents, at: 0, in: text) }
        return (doc, text)
    }

    private func assertThrowsDocError<T>(
        _ expression: @autoclosure () throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertTrue(error is AutomergeError, "Expected a AutomergeError, got \(error)", file: file, line: line)
        }
    }

    // MARK: Unmark

    func testUnmarkRemovesAMarkFromPartOfItsRange() throws {
        let (doc, text) = try textDocument("abcdefghij")
        try doc.change { try $0.mark(0..<10, name: "bold", value: .bool(true), expand: .after, in: text) }
        try doc.change { try $0.unmark(4..<10, name: "bold", expand: .none, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("abcd", marks: bold),
            .text("efghij", marks: [:]),
        ])
    }

    func testUnmarkInTheMiddleSplitsTheMark() throws {
        let (doc, text) = try textDocument("abcdefghij")
        try doc.change { try $0.mark(0..<10, name: "bold", value: .bool(true), expand: .after, in: text) }
        try doc.change { try $0.unmark(3..<6, name: "bold", expand: .none, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("abc", marks: bold),
            .text("def", marks: [:]),
            .text("ghij", marks: bold),
        ])
    }

    func testUnmarkLeavesOtherMarksAlone() throws {
        let (doc, text) = try textDocument("abcdef")
        try doc.change { try $0.mark(0..<6, name: "bold", value: .bool(true), expand: .after, in: text) }
        try doc.change { try $0.mark(0..<6, name: "italic", value: .bool(true), expand: .after, in: text) }
        try doc.change { try $0.unmark(0..<6, name: "italic", expand: .none, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("abcdef", marks: bold)])
    }

    func testUnmarkingTextWithoutTheMarkChangesNothing() throws {
        let (doc, text) = try textDocument("abcdef")
        try doc.change { try $0.mark(0..<3, name: "bold", value: .bool(true), expand: .none, in: text) }
        try doc.change { try $0.unmark(3..<6, name: "bold", expand: .none, in: text) }
        try doc.change { try $0.unmark(0..<6, name: "italic", expand: .none, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("abc", marks: bold),
            .text("def", marks: [:]),
        ])
    }

    func testUnmarkMergesWithAPeersEdits() throws {
        let (doc, text) = try textDocument("abcdef")
        try doc.change { try $0.mark(0..<6, name: "bold", value: .bool(true), expand: .after, in: text) }

        let peer = doc.snapshot.fork()
        try peer.change { try $0.insert("X", at: 0, in: text) }
        try doc.change { try $0.unmark(3..<6, name: "bold", expand: .none, in: text) }
        try doc.merge(peer.snapshot)

        XCTAssertEqual(try doc.snapshot.string(of: text), "Xabcdef")
        XCTAssertEqual(try doc.snapshot.marks(in: text).map(\.name), ["bold"])
        XCTAssertEqual(try doc.snapshot.marks(in: text).first?.range.upperBound, 4)
    }

    func testUnmarkRejectsARangeOutOfBounds() throws {
        let (doc, text) = try textDocument("abc")
        try doc.change { try $0.mark(0..<3, name: "bold", value: .bool(true), expand: .none, in: text) }
        assertThrowsDocError(try doc.change { try $0.unmark(0..<4, name: "bold", expand: .none, in: text) })
        assertThrowsDocError(try doc.change { try $0.unmark(4..<4, name: "bold", expand: .none, in: text) })
        assertThrowsDocError(try doc.change { try $0.unmark(0..<(.max), name: "bold", expand: .none, in: text) })
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("abc", marks: bold)], "A rejected unmark changes nothing")
    }

    // MARK: Moving cursors

    func testCursorsMoveToTheChosenSideWhenTheirElementIsDeleted() throws {
        let (doc, text) = try textDocument("ABC")
        let after = try doc.snapshot.cursor(at: 1, in: text, bias: .after)
        let before = try doc.snapshot.cursor(at: 1, in: text, bias: .before)
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 1)
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 1)

        try doc.change { try $0.remove(1..<2, from: text) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "AC")
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 1, "An after cursor moves to C")
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 0, "A before cursor moves to A")
    }

    func testTheDefaultCursorMovesAfter() throws {
        let (doc, text) = try textDocument("ABC")
        let cursor = try doc.snapshot.cursor(at: 1, in: text)
        try doc.change { try $0.remove(1..<2, from: text) }
        XCTAssertEqual(try doc.snapshot.position(of: cursor, in: text), 1)
    }

    func testCursorsFollowTheirElementWhileItExists() throws {
        let (doc, text) = try textDocument("ABC")
        let after = try doc.snapshot.cursor(at: 1, in: text, bias: .after)
        let before = try doc.snapshot.cursor(at: 1, in: text, bias: .before)

        try doc.change { try $0.insert("ZZ", at: 0, in: text) }
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 3)
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 3)
    }

    func testCursorsWithNoNeighbourGoToTheEnds() throws {
        let (doc, text) = try textDocument("ABC")
        let after = try doc.snapshot.cursor(at: 1, in: text, bias: .after)
        let before = try doc.snapshot.cursor(at: 1, in: text, bias: .before)

        try doc.change { try $0.remove(0..<3, from: text) }
        try doc.change { try $0.insert("new", at: 0, in: text) }
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 3, "No later element is left, so it's at the end")
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 0, "No earlier element is left, so it's at the start")
    }

    func testACursorAtTheEndStaysAtTheEnd() throws {
        let (doc, text) = try textDocument("ABC")
        let before = try doc.snapshot.cursor(at: 3, in: text, bias: .before)
        let after = try doc.snapshot.cursor(at: 3, in: text, bias: .after)

        try doc.change { try $0.insert("DEF", at: 3, in: text) }
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 6)
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 6)
    }

    func testMovingCursorsAtHeads() throws {
        let (doc, text) = try textDocument("ABC")
        let heads = doc.heads
        try doc.change { try $0.insert("ZZ", at: 0, in: text) }

        let before = try doc.snapshot(at: heads).cursor(at: 1, in: text, bias: .before)
        let after = try doc.snapshot(at: heads).cursor(at: 1, in: text, bias: .after)
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 3, "Position 1 at the earlier heads was B")

        try doc.change { try $0.remove(3..<4, from: text) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "ZZAC")
        XCTAssertEqual(try doc.snapshot.position(of: before, in: text), 2)
        XCTAssertEqual(try doc.snapshot.position(of: after, in: text), 3)
    }

    func testMovingCursorsInLists() throws {
        let doc = Document()
        let list = try doc.change { try $0.makeList("list") }.result
        for (index, value) in ["a", "b", "c"].enumerated() {
            try doc.change { try $0.insert(.string(value), at: index, in: list) }
        }
        let before = try doc.snapshot.cursor(at: 1, in: list, bias: .before)
        let after = try doc.snapshot.cursor(at: 1, in: list, bias: .after)

        try doc.change { try $0.remove(at: 1, from: list) }
        XCTAssertEqual(try doc.snapshot.position(of: before, in: list), 0)
        XCTAssertEqual(try doc.snapshot.position(of: after, in: list), 1)
    }

    // MARK: Update spans

    func testUpdateSpansFillsAnEmptyTextObject() throws {
        let (doc, text) = try textDocument()
        let spans: [Span] = [
            .block(["type": .scalar(.string("paragraph"))]),
            .text("Hello, ", marks: [:]),
            .text("world", marks: bold),
        ]
        try doc.change { try $0.update(text, to: spans) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), spans)
        XCTAssertEqual(try doc.snapshot.string(of: text), "\u{FFFC}Hello, world")
    }

    func testUpdateSpansChangesOnlyWhatDiffers() throws {
        let (doc, text) = try textDocument("Hello world")
        let cursor = try doc.snapshot.cursor(at: 6, in: text)

        try doc.change { try $0.update(text, to: [.text("Hello brave world", marks: [:])]) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello brave world")
        XCTAssertEqual(try doc.snapshot.position(of: cursor, in: text), 12, "The w is the same character as before")
    }

    func testUpdateSpansMergesWithAPeersEdits() throws {
        let (doc, text) = try textDocument("Hello world")
        let peer = doc.snapshot.fork()
        try peer.change { try $0.insert("!", at: 11, in: text) }

        try doc.change { try $0.update(text, to: [.text("Hello brave world", marks: [:])]) }
        try doc.merge(peer.snapshot)
        XCTAssertEqual(try doc.snapshot.string(of: text), "Hello brave world!")
    }

    // Core's own updateSpans gets these wrong: https://github.com/automerge/automerge/issues/1840
    func testUpdateSpansRemovesWholeCharacters() throws {
        for encoding in [TextEncoding.graphemeCluster, .unicodeScalar, .utf16, .utf8] {
            for (old, new) in [
                ("I ❤️ tea", "I like tea"),
                ("Go 🇬🇧 now", "Go 🇫🇷 now"),
                ("ok 👍🏽", "ok 👍🏿"),
                ("a 👩‍💻 b", "a dev b"),
                ("cafe\u{301}", "cafe"),
                ("🇬🇧 one two three", "one two four"),
            ] {
                let doc = Document(textEncoding: encoding)
                let text = try doc.change { try $0.makeText("text") }.result
                try doc.change { try $0.update(text, to: [.text(old, marks: [:])]) }
                try doc.change { try $0.update(text, to: [.text(new, marks: bold)]) }
                // Compare code points: Swift's == treats some different sequences as equal.
                XCTAssertEqual(Array(try doc.snapshot.string(of: text).unicodeScalars), Array(new.unicodeScalars))
                XCTAssertEqual(try doc.snapshot.spans(in: text), [.text(new, marks: bold)])
            }
        }
    }

    func testUpdateSpansMergesWithAPeersEditsAroundAFlag() throws {
        let (doc, text) = try textDocument("🇬🇧 one two three")
        let peer = doc.snapshot.fork()
        try peer.change { try $0.insert("and ", at: 7, in: text) }
        XCTAssertEqual(try peer.snapshot.string(of: text), "🇬🇧 one and two three")

        try doc.change { try $0.update(text, to: [
            .block(["type": .scalar(.string("heading"))]),
            .text("🇫🇷 one two four", marks: [:]),
        ]) }
        try doc.merge(peer.snapshot)
        XCTAssertEqual(Array(try doc.snapshot.string(of: text).unicodeScalars), Array("\u{FFFC}🇫🇷 one and two four".unicodeScalars))
    }

    func testUpdateSpansAddsAndRemovesMarks() throws {
        let (doc, text) = try textDocument("Hello world")
        try doc.change { try $0.update(text, to: [
            .text("Hello ", marks: [:]),
            .text("world", marks: bold),
        ]) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("Hello ", marks: [:]), .text("world", marks: bold)])

        try doc.change { try $0.update(text, to: [.text("Hello world", marks: [:])]) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("Hello world", marks: [:])])
    }

    func testUpdateSpansAddsAndRemovesBlocks() throws {
        let (doc, text) = try textDocument("onetwo")
        let paragraph: [String: AutomergeValue] = ["type": .scalar(.string("paragraph"))]
        let split: [Span] = [
            .block(paragraph),
            .text("one", marks: [:]),
            .block(paragraph),
            .text("two", marks: [:]),
        ]
        try doc.change { try $0.update(text, to: split) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), split)

        try doc.change { try $0.update(text, to: [.text("onetwo", marks: [:])]) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("onetwo", marks: [:])])
    }

    // Core's own updateSpans gets these wrong: https://github.com/automerge/automerge/issues/1842
    func testUpdateSpansRefusesBlocksInUTF8() throws {
        let block = Span.block(["type": .scalar(.string("paragraph"))])
        for encoding in [TextEncoding.graphemeCluster, .unicodeScalar, .utf16, .utf8] {
            for (hasBlock, new) in [
                (true, [block, .text("abcdef", marks: [:])]),
                (true, [block, .text("abcXdef", marks: bold)]),
                (true, [.text("abcdef", marks: [:])]),
                (false, [block, .text("abcdef", marks: [:])]),
            ] as [(Bool, [Span])] {
                let doc = Document(textEncoding: encoding)
                let text = try doc.change { try $0.makeText("text", "abcdef") }.result
                if hasBlock {
                    try doc.change { try $0.insertBlock(["type": .scalar(.string("paragraph"))], at: 0, in: text) }
                }
                let (old, heads) = (try doc.snapshot.spans(in: text), doc.heads)
                if encoding == .utf8 {
                    XCTAssertThrowsError(try doc.change { try $0.update(text, to: new) }) { error in
                        guard case AutomergeError.unexpected = error else { return XCTFail("\(error)") }
                    }
                    XCTAssertEqual(try doc.snapshot.spans(in: text), old)
                    XCTAssertEqual(doc.heads, heads)
                } else {
                    try doc.change { try $0.update(text, to: new) }
                    XCTAssertEqual(try doc.snapshot.spans(in: text), new, "\(encoding)")
                }
            }

            let doc = Document(textEncoding: encoding)
            let text = try doc.change { try $0.makeText("text", "abcdef") }.result
            try doc.change { try $0.update(text, to: [.text("abcXdef", marks: bold)]) }
            XCTAssertEqual(try doc.snapshot.spans(in: text), [.text("abcXdef", marks: bold)], "\(encoding)")
        }
    }

    func testRefusedUpdateSpansKeepsTheTransactionsOtherEdits() throws {
        let doc = Document(textEncoding: .utf8)
        let text = try doc.change { try $0.makeText("text", "abcdef") }.result
        let block = Span.block(["type": .scalar(.string("paragraph"))])

        // Catch the error, so that rolling back the transaction can't hide a partial update.
        try doc.change { edit in
            try edit.insertBlock(["type": .scalar(.string("paragraph"))], at: 0, in: text)
            do {
                try edit.update(text, to: [block, .text("abcXdef", marks: bold)])
                XCTFail("The update should throw")
            } catch AutomergeError.unexpected {}
            XCTAssertEqual(try edit.spans(in: text), [block, .text("abcdef", marks: [:])])
            try edit.insert("!", at: 9, in: text)
        }
        XCTAssertEqual(try doc.snapshot.spans(in: text), [block, .text("abcdef!", marks: [:])])
    }

    func testUpdateSpansWithTheCurrentSpansChangesNothing() throws {
        let (doc, text) = try textDocument("Hello world")
        try doc.change { try $0.mark(0..<5, name: "bold", value: .bool(true), expand: .after, in: text) }
        try doc.change { try $0.insertBlock(["type": .scalar(.string("paragraph"))], at: 0, in: text) }
        let spans = try doc.snapshot.spans(in: text)
        let heads = doc.heads

        try doc.change { try $0.update(text, to: spans) }
        XCTAssertEqual(try doc.snapshot.spans(in: text), spans)
        XCTAssertEqual(doc.heads, heads, "Nothing changed, so there's no new change")
    }

    func testUpdateSpansMarksExpandAsConfigured() throws {
        for (expand, expected) in [(MarkExpansion.after, true), (MarkExpansion.none, false)] {
            let (doc, text) = try textDocument("abc")
            try doc.change { try $0.update(text, to: [.text("abc", marks: bold)], expand: expand) }
            try doc.change { try $0.insert("X", at: 3, in: text) }
            let marked = try doc.snapshot.spans(in: text) == [.text("abcX", marks: bold)]
            XCTAssertEqual(marked, expected, "defaultExpand \(expand)")
        }
    }

    func testUpdateSpansExpandsNamedMarksAsConfigured() throws {
        let (doc, text) = try textDocument("abc")
        let marks: [String: ScalarValue] = ["bold": .bool(true), "link": .string("https://example.com")]
        try doc.change { try $0.update(text, to: [.text("abc", marks: marks)], expand: .after, expandByMark: ["link": .none]) }
        try doc.change { try $0.insert("X", at: 3, in: text) }

        XCTAssertEqual(try doc.snapshot.spans(in: text), [
            .text("abc", marks: marks),
            .text("X", marks: bold),
        ])
    }
}
