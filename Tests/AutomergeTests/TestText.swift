import Automerge
import XCTest

class TextTestCase: XCTestCase {
    func testInsertAfterMultiScalarFlag() throws {
        let doc = Document()
        let textId = try doc.change { try $0.makeText("text") }.result

        try doc.change { try $0.insert("🇬🇧", at: 0, in: textId) }
        try doc.change { try $0.insert("a", at: "🇬🇧".unicodeScalars.count, in: textId) }
        let content = try doc.snapshot.string(of: textId)

        XCTAssertEqual(content, "🇬🇧a")
    }

    func testGetText() throws {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello world!", at: 0, in: text) }
        XCTAssertEqual(try! doc.snapshot.string(of: text), "hello world!")
    }

    func testGetTextAt() throws {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello world!", at: 0, in: text) }

        let heads = doc.heads

        let doc2 = doc.snapshot.fork()

        try doc2.change { try $0.insert("wonderful ", at: 6, in: text) }
        try doc.change { try $0.replace(0..<5, with: "Greetings", in: text) }

        try doc.merge(doc2.snapshot)

        XCTAssertEqual(try! doc.snapshot.string(of: text), "Greetings wonderful world!")
        XCTAssertEqual(try! doc.snapshot(at: heads).string(of: text), "hello world!")
    }

    func testTextUpdate() throws {
        let doc = Document()
        let text = try doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello world!", at: 0, in: text) }
        XCTAssertEqual(try doc.snapshot.string(of: text), "hello world!")

        try doc.change { try $0.update(text, to: "A new text entry.") }
        XCTAssertEqual(try doc.snapshot.string(of: text), "A new text entry.")
    }

    func testTextCursor() throws {
        let doc = Document()
        let text = try! doc.change { try $0.makeText("text") }.result
        try doc.change { try $0.insert("hello world!", at: 0, in: text) }

        let heads = doc.heads

        let c_hello = try! doc.snapshot.cursor(at: 0, in: text)
        XCTAssertEqual(try! doc.snapshot.position(of: c_hello, in: text), 0)

        let c_world = try! doc.snapshot.cursor(at: 6, in: text)
        XCTAssertEqual(try! doc.snapshot.position(of: c_world, in: text), 6)

        try doc.change { try $0.insert("wonderful ", at: 6, in: text) }
        XCTAssertEqual(try! doc.snapshot.string(of: text), "hello wonderful world!")
        XCTAssertEqual(try! doc.snapshot.position(of: c_hello, in: text), 0)
        XCTAssertEqual(try! doc.snapshot.position(of: c_world, in: text), 16)

        try doc.change { try $0.replace(0..<5, with: "Greetings", in: text) }
        XCTAssertEqual(try! doc.snapshot.string(of: text), "Greetings wonderful world!")
        XCTAssertEqual(try! doc.snapshot.position(of: c_hello, in: text), 9)
        XCTAssertEqual(try! doc.snapshot.position(of: c_world, in: text), 20)
        XCTAssertEqual(try! doc.snapshot(at: heads).position(of: c_world, in: text), 6)

        // let's time travel with cursor
        let c_heads_world = try! doc.snapshot(at: heads).cursor(at: 6, in: text)
        XCTAssertEqual(try! doc.snapshot.position(of: c_heads_world, in: text), 20)
        XCTAssertEqual(c_heads_world.description, c_world.description)
    }

    func testCursorAtEndDocument() throws {
        let doc = Document(textEncoding: .graphemeCluster)
        let text = try! doc.change { try $0.makeText("text") }.result

        try doc.change { try $0.insert("hello world!", at: 0, in: text) }
        let c_hello = try! doc.snapshot.cursor(at: doc.snapshot.count(of: text), in: text)
        try doc.change { try $0.insert("🏡🧑‍🧑‍🧒‍🧒", at: doc.snapshot.count(of: text), in: text) }

        let position = try! doc.snapshot.position(of: c_hello, in: text)
        XCTAssertEqual(position, "hello world!🏡🧑‍🧑‍🧒‍🧒".count)
    }

    func testRepeatedTextInsertion() throws {
        let characterCollection: [String] =
            "a bcdef ghijk lmnop qrstu vwxyz ABCD EFGHI JKLMN OPQRS TUVWX YZ😀😎🤓⚁ ♛⛺︎🕰️⏰⏲️ ⏱️🧭".map { char in
                String(char)
            }

        let doc = Automerge.Document()
        let text = try doc.change { try $0.makeText("text") }.result
        var stringLength = try doc.snapshot.count(of: text)
        XCTAssertEqual(stringLength, 0)

        for _ in 0 ... 5000 {
            let stringToInsert = characterCollection.randomElement() ?? " "
            try stringLength = doc.snapshot.count(of: text)
            // print("Adding '\(stringToInsert)' at \(stringLength)")
            try! doc.change { try $0.insert(stringToInsert, at: stringLength, in: text) }
            // print("Combined text: \(try doc.snapshot.string(of: text))")
        }

        // flaky assertion, don't do it :: because length is in UTF-8 codepoints, not!!! grapheme clusters.
        // XCTAssertEqual(stringLength, 5)
    }
}
