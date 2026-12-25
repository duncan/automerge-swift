import Automerge
import Foundation
import Testing

@Suite struct ConvenienceTests {
    @Test func valuesHaveTypedAccessors() throws {
        let document = Document()
        let body = try document.change { edit in
            try edit.set("title", to: "Trip")
            try edit.set("days", to: 3)
            try edit.set("open", to: true)
            try edit.set("cost", to: 1.5)
            try edit.set("votes", to: .counter(2))
            try edit.set("end", to: .null)
            return try edit.makeText("body", "Hi")
        }.result
        let snapshot = document.snapshot
        #expect(try snapshot["title"]?.stringValue == "Trip")
        #expect(try snapshot["days"]?.intValue == 3)
        #expect(try snapshot["open"]?.boolValue == true)
        #expect(try snapshot["cost"]?.doubleValue == 1.5)
        #expect(try snapshot["votes"]?.counterValue == 2)
        #expect(try snapshot["votes"]?.intValue == nil)
        #expect(try snapshot["end"]?.isNull == true)
        #expect(try snapshot["body"]?.textID == body)
        #expect(try snapshot["body"]?.stringValue == nil)
        let contents = try snapshot.contents()
        #expect(contents["title"]?.stringValue == "Trip")
        #expect(contents["body"]?.textValue == "Hi")
    }

    @Test func undatedChangesHaveNoTimestamp() throws {
        let document = Document()
        try document.change(at: nil) { try $0.set("a", to: 1) }
        try document.change(at: Date(timeIntervalSince1970: 60)) { try $0.set("a", to: 2) }
        let changes = try document.snapshot.changes()
        #expect(changes.map(\.timestamp) == [nil, Date(timeIntervalSince1970: 60)])
        #expect(document.change(with: changes[0].hash)?.timestamp == nil)
    }

    @Test func cursorsForTheStartAndEndStayThere() throws {
        let document = Document()
        let body = try document.change { try $0.makeText("body", "middle") }.result
        try document.change { edit in
            try edit.insert("start ", at: 0, in: body)
            try edit.append(" end", to: body)
        }
        let snapshot = document.snapshot
        #expect(try snapshot.string(of: body) == "start middle end")
        #expect(try snapshot.position(of: .start, in: body) == 0)
        #expect(try snapshot.position(of: .end, in: body) == snapshot.count(of: body))
        #expect(try snapshot.cursor(at: 100, in: body) == .end)
    }

    @Test func rangesCanBeRemoved() throws {
        let document = Document()
        let (list, body) = try document.change {
            try ($0.makeList("list", [1, 2, 3, 4]), $0.makeText("body", "abcd"))
        }.result
        try document.change { edit in
            try edit.remove(1 ..< 3, from: list)
            try edit.remove(1 ..< 3, from: body)
        }
        #expect(try document.snapshot.contents() == ["list": [1, 4], "body": .text("ad")])
    }

    @Test func idsCompareBothWays() throws {
        let document = Document()
        let (list, other) = try document.change { try ($0.makeList("a"), $0.makeList("b")) }.result
        let any = AnyObjectID(list)
        #expect(any == list && list == any)
        #expect(any != other && other != any)
        #expect(!(any != list) && !(list != any))
    }

    @Test func anEventListsThePatchesOfOneObject() throws {
        let document = Document()
        let (list, body) = try document.change { try ($0.makeList("list"), $0.makeText("body")) }.result
        let event = try document.change { edit in
            try edit.append(1, to: list)
            try edit.append("a", to: body)
        }.event
        #expect(try event.patches().count == 2)
        let patches = try event.patches(in: body)
        #expect(patches.count == 1)
        #expect(patches.allSatisfy { $0.object == body })
    }

    @Test func aRescuedDocumentHasAnAuthor() throws {
        let author = AuthorID(uuid: UUID())
        let document = Document()
        try document.change { try $0.set("a", to: 1) }
        let rescued = try Document.rescue(document.save(), author: author)
        #expect(rescued.author == author)
        #expect(try rescued.snapshot.changes().map(\.author) == [author])
        #expect(try rescued.snapshot.contents() == ["a": 1])
    }

    @Test func transactionsAndSnapshotsHaveTheTextEncoding() throws {
        let document = Document(textEncoding: .utf16)
        #expect(document.snapshot.textEncoding == .utf16)
        try document.change { #expect($0.textEncoding == .utf16) }
    }

    @Test func syncStateIsShared() throws {
        let document = Document()
        try document.change { try $0.set("a", to: 1) }
        let state = SyncState()
        let same = state
        _ = document.syncMessage(for: state)
        #expect(state === same)
        same.isReadOnly = true
        #expect(state.isReadOnly)
    }
}
