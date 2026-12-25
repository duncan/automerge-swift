import Automerge
import Foundation
import Testing

/// Reads a document that Automerge's JavaScript library made, with a value of every type.
@Test func readsADocumentFromAnotherLibrary() throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/Corpus/interop/exemplar")
    let contents = try Document(Data(contentsOf: file)).snapshot.contents()

    #expect(contents["title"] == "Hello 🇬🇧👨‍👨‍👧‍👦😀")
    #expect(contents["notes"] == .text("🇬🇧👨‍👨‍👧‍👦😀"))
    #expect(contents["timestamp"] == .scalar(.timestamp(Date(timeIntervalSince1970: -905_182_979))))
    #expect(contents["location"] == "https://automerge.org/")
    #expect(contents["counter"] == .scalar(.counter(5)))
    #expect(contents["int"] == -4)
    #expect(contents["uint"] == .scalar(.uint(.max)))
    #expect(contents["fp"] == 3.14159267)
    #expect(contents["bytes"] == .scalar(.bytes(Data([0x85, 0x6F, 0x4A, 0x83]))))
    #expect(contents["bool"] == true)
}

/// Positions count in the document's text encoding, so the family emoji is 25, 11, 7 or 1 wide.
@Test(arguments: [(TextEncoding.utf8, 25), (.utf16, 11), (.unicodeScalar, 7), (.graphemeCluster, 1)])
func insertsAtPositionsInTheTextEncoding(encoding: TextEncoding, width: Int) throws {
    let document = Document(textEncoding: encoding)
    let text = try document.change { edit in
        let text = try edit.makeText("text", "init: ")
        try edit.insert("🧑‍🧑‍🧒‍🧒", at: 6, in: text)
        try edit.insert("+🎄", at: 6 + width, in: text)
        return text
    }.result
    #expect(try document.snapshot.string(of: text) == "init: 🧑‍🧑‍🧒‍🧒+🎄")
}

@Test func aChangeIsDatedNowByDefault() throws {
    let document = Document()
    let start = Date()
    try document.change { try $0.set("a", to: 1) }
    let change = try #require(document.snapshot.changes().last)
    #expect(change.message == nil)
    #expect(try abs(#require(change.timestamp).timeIntervalSince(start)) < 3)
}
