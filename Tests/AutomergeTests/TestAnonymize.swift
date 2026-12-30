import Automerge
import Foundation
import XCTest

class AnonymizeTestCase: XCTestCase {
    private let encodings: [TextEncoding] = [.unicodeScalar, .utf8, .utf16, .graphemeCluster]

    /// A document whose private values all contain one of ``secrets``, some of them only in its history.
    private func privateDocument(_ encoding: TextEncoding = .unicodeScalar) throws -> Document {
        let author = try XCTUnwrap(AuthorID(data: Data("author-olivia".utf8)))
        let document = Document(textEncoding: encoding, author: author)
        let notes = try document.change(message: "message-quartz", at: Date(timeIntervalSince1970: 1_700_000_000)) { edit in
            try edit.set("key-walnut", to: "string-harbor")
            try edit.set("bytes", to: .bytes(Data("bytes-meadow".utf8)))
            try edit.set("overwritten", to: "overwritten-falcon")
            try edit.makeList("list", ["item-copper", .int(987_654_321)])
            return try edit.makeText("notes", "text-violet Привет 👋\nsecond line")
        }.result
        try document.change { edit in
            try edit.mark(0 ..< 4, name: "mark-saffron", value: "markvalue-ember", expand: .none, in: notes)
            try edit.set("overwritten", to: "replaced-lantern")
            try edit.set("removed-cobalt", to: "removed-thistle")
        }
        try document.change { try $0.remove("removed-cobalt") }
        let peer = document.snapshot.fork()
        try peer.change { try $0.set("key-walnut", to: "conflict-juniper") }
        try document.change { try $0.set("key-walnut", to: "conflict-magnolia") }
        try document.merge(peer.snapshot)
        return document
    }

    private let secrets = [
        "olivia", "quartz", "walnut", "harbor", "meadow", "falcon", "copper", "violet", "Привет", "👋", "second", "saffron",
        "ember", "lantern", "cobalt", "thistle", "juniper", "magnolia",
    ]

    /// Every string, key, message and author that the history holds, read through the public API.
    private func contents(_ document: Document) throws -> String {
        var found = [String]()
        for metadata in try document.snapshot.changes() {
            let change = try XCTUnwrap(document.change(with: metadata.hash))
            found.append("\(change.message ?? "") \(change.recordedAuthor.map { String(decoding: $0.data, as: UTF8.self) } ?? "")")
            // Text is stored a character at a time, so join the strings that one change sets.
            var joined = ""
            for operation in try change.operations() {
                if case let .set(.scalar(.string(value))) = operation.action { joined += value }
                if case let .set(.scalar(.bytes(value))) = operation.action { found.append(String(decoding: value, as: UTF8.self)) }
                found.append("\(operation.place) \(operation.action)")
            }
            found.append(joined)
        }
        return found.joined(separator: "\n")
    }

    func testPrivateContentIsNowhereInTheHistory() throws {
        for encoding in encodings {
            let document = try privateDocument(encoding)
            let original = try contents(document)
            for secret in secrets { XCTAssertTrue(original.contains(secret), "The test can't see \(secret)") }

            let copy = try Document(document.snapshot.anonymized().save(), textEncoding: encoding)
            let anonymized = try contents(copy)
            for secret in secrets { XCTAssertFalse(anonymized.contains(secret), "\(secret) is in the copy, \(encoding)") }
            XCTAssertFalse(anonymized.contains("987654321"))
            XCTAssertEqual(copy.authors, [])
        }
    }

    func testPrivateContentIsNotInTheSavedBytes() throws {
        // Saved data is compressed when it's long, so keep each document short enough to be stored as it is.
        for secret in ["walnut", "harbor", "Привет"] {
            let document = Document()
            try document.change(message: secret) { edit in
                try edit.set(secret, to: .string(secret))
                try edit.set("bytes", to: .bytes(Data(secret.utf8)))
            }
            XCTAssertNotNil(document.save().range(of: Data(secret.utf8)))
            XCTAssertNil(try document.snapshot.anonymized().save().range(of: Data(secret.utf8)))
        }
    }

    func testTheShapeAndHistoryStay() throws {
        for encoding in encodings {
            let document = try privateDocument(encoding)
            let copy = try document.snapshot.anonymized()
            XCTAssertEqual(copy.textEncoding, encoding)

            let (before, after) = try (document.snapshot.changes(), copy.snapshot.changes())
            XCTAssertEqual(before.count, after.count)
            XCTAssertEqual(before.map(\.sequenceNumber), after.map(\.sequenceNumber))
            XCTAssertEqual(before.map(\.startOp), after.map(\.startOp))
            XCTAssertEqual(before.map(\.maxOp), after.map(\.maxOp))
            XCTAssertEqual(Set(before.map(\.actorID)).count, Set(after.map(\.actorID)).count)
            XCTAssertTrue(Set(before.map(\.actorID)).isDisjoint(with: after.map(\.actorID)))
            XCTAssertTrue(Set(before.map(\.hash)).isDisjoint(with: after.map(\.hash)))
            XCTAssertEqual(before.map { $0.message?.count }, after.map { $0.message?.count })

            let (keys, newKeys) = try (document.snapshot.keys(), copy.snapshot.keys())
            XCTAssertEqual(keys.map(\.utf8.count).sorted(), newKeys.map(\.utf8.count).sorted())
            XCTAssertTrue(Set(keys).isDisjoint(with: newKeys))
            XCTAssertEqual(try newKeys.filter { try copy.snapshot.candidates($0).count == 2 }.count, 1, "The conflict stays")

            let text = try XCTUnwrap(document.snapshot["notes"]?.textID)
            let newText = try XCTUnwrap(newKeys.compactMap { try copy.snapshot[$0]?.textID }.first)
            let (string, newString) = try (document.snapshot.string(of: text), copy.snapshot.string(of: newText))
            XCTAssertEqual(string.utf8.count, newString.utf8.count)
            XCTAssertEqual(string.utf16.count, newString.utf16.count)
            for (old, new) in zip(string.unicodeScalars, newString.unicodeScalars) {
                // Spaces and line breaks stay. Nothing else does.
                XCTAssertEqual(old == new, old.properties.isWhitespace, "\(old)")
            }
            XCTAssertEqual(try document.snapshot.count(of: text), try copy.snapshot.count(of: newText))
            XCTAssertEqual(
                try document.snapshot.marks(in: text).map(\.range), try copy.snapshot.marks(in: newText).map(\.range)
            )
        }
    }

    func testEqualCharactersInKeysAndNonASCIITextStayEqual() throws {
        let document = Document()
        try document.change { try $0.set("abba", to: 1) }
        let key = try Array(XCTUnwrap(document.snapshot.anonymized().snapshot.keys().first))
        XCTAssertEqual(key[0], key[3])
        XCTAssertEqual(key[1], key[2])

        let list = try document.change { try $0.makeList("list", ["ж", "ж", "ш"]) }.result
        let values = try document.snapshot.values(in: list)
        XCTAssertEqual(values.count, 3)
        let snapshot = try document.snapshot.anonymized().snapshot
        let newList = try XCTUnwrap(snapshot.keys().compactMap { try snapshot[$0]?.listID }.first)
        let newValues = try snapshot.values(in: newList).compactMap(\.stringValue)
        XCTAssertEqual(newValues[0], newValues[1])
        XCTAssertNotEqual(newValues[0], newValues[2])
    }

    func testWhitespaceAndControlCharactersStayInStringsTextAndMessages() throws {
        let kept = (0 ..< 0x20).map { Unicode.Scalar(UInt8($0)) } + [" ", "\u{7F}", "\u{A0}", "\u{2003}"]
        var original = String.UnicodeScalarView()
        for scalar in kept { original.append(contentsOf: ["a", scalar]) }
        let document = Document()
        try document.change(message: String(original)) { edit in
            try edit.set("string", to: .string(String(original)))
            try edit.makeText("text", String(original))
        }
        let copy = try document.snapshot.anonymized().snapshot
        var results = try copy.changes().compactMap(\.message)
        for key in try copy.keys() {
            if let string = try copy[key]?.stringValue { results.append(string) }
            if let text = try copy[key]?.textID { results.append(try copy.string(of: text)) }
        }
        XCTAssertEqual(results.count, 3)
        for result in results {
            let scalars = Array(result.unicodeScalars)
            XCTAssertEqual(scalars.count, original.count)
            for (index, scalar) in kept.enumerated() where scalars.count == original.count {
                XCTAssertNotEqual(scalars[2 * index], "a")
                XCTAssertEqual(scalars[2 * index + 1], scalar)
            }
        }
    }

    func testOneGraphemeClusterCanBecomeSeveral() throws {
        let document = Document(textEncoding: .graphemeCluster)
        let text = try document.change { try $0.makeText("text", "a👍🏽b") }.result
        let copy = try document.snapshot.anonymized().snapshot
        let newText = try XCTUnwrap(copy.keys().compactMap { try copy[$0]?.textID }.first)
        let (string, newString) = try (document.snapshot.string(of: text), copy.string(of: newText))
        XCTAssertEqual(string.unicodeScalars.count, newString.unicodeScalars.count)
        XCTAssertEqual(string.utf16.count, newString.utf16.count)
        XCTAssertGreaterThanOrEqual(try copy.count(of: newText), try document.snapshot.count(of: text))
    }

    func testAnEarlierVersionLeavesOutLaterChanges() throws {
        let document = Document()
        try document.change { try $0.set("a", to: 1) }
        let early = document.snapshot
        try document.change { try $0.set("b", to: 2) }
        XCTAssertEqual(try early.anonymized().snapshot.changes().count, 1)
        XCTAssertEqual(try document.snapshot.anonymized().snapshot.changes().count, 2)
    }

    func testTheOriginalStaysAsItWasAndTheCopyCanBeEdited() throws {
        let document = try privateDocument()
        let saved = document.save()
        let copy = try document.snapshot.anonymized()
        XCTAssertEqual(document.save(), saved)
        XCTAssertNotNil(document.author)
        XCTAssertNil(copy.author)

        try copy.change { try $0.set("added", to: true) }
        XCTAssertEqual(try Document(copy.save()).snapshot["added"]?.boolValue, true)
        XCTAssertEqual(copy.authors, [])
        XCTAssertNotEqual(try document.snapshot.anonymized().save(), try document.snapshot.anonymized().save())
    }

    func testAnOpenTransactionIsLeftOut() throws {
        let document = Document()
        try document.change { try $0.set("a", to: 1) }
        var transaction = document.begin()
        try transaction.set("b", to: 2)
        XCTAssertEqual(try document.snapshot.anonymized().snapshot.keys().count, 1)
        transaction.commit()
        XCTAssertEqual(try document.snapshot.keys(), ["a", "b"])
    }

    func testAnEmptyDocumentGivesAnEmptyCopy() throws {
        let copy = try Document().snapshot.anonymized()
        XCTAssertEqual(try copy.snapshot.keys(), [])
        XCTAssertTrue(copy.heads.hashes.isEmpty)
    }
}
