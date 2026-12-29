import Automerge
import AutomergeCodable
import Foundation
import Testing

private struct Item: Codable, Equatable { var id: String; var name: String }
private struct Model: Codable, Equatable {
    var title = "Trip"
    var notes: AutomergeText = ""
    var votes: Counter = 0
    var tags: [String] = []
    var items: [Item] = []
}

private func document(_ model: Model) throws -> Document {
    let doc = Document()
    try doc.change { try $0.encode(model) }
    return doc
}

@Test func storesEachTypeAsAutomergesOwn() throws {
    struct Values: Codable, Equatable {
        var name = "Joe"
        var ratio = 3.5
        var flag = true
        var count = 5
        var size: UInt8 = 7
        var date = Date(timeIntervalSince1970: 1)
        var data = Data("hello".utf8)
        var url = URL(string: "http://url.com")!
        var id = UUID(uuidString: "99CEBB16-1062-4F21-8837-CF18EC09DCD7")!
        var text: AutomergeText = "Hello"
        var votes: Counter = 3
        var list: [Int?] = [1, nil]
    }
    let doc = Document()
    try doc.change { try $0.encode(Values()) }
    #expect(try doc.snapshot.contents() == [
        "name": "Joe", "ratio": 3.5, "flag": true, "count": 5, "size": .uint(7),
        "date": .timestamp(Date(timeIntervalSince1970: 1)), "data": .bytes(Data("hello".utf8)),
        "url": "http://url.com", "id": "99CEBB16-1062-4F21-8837-CF18EC09DCD7",
        "text": .text("Hello"), "votes": .counter(3), "list": [1, .null],
    ])
    #expect(try doc.snapshot.decode(Values.self) == Values())
}

@Test func encodingTheSameValueChangesNothing() throws {
    let model = Model(notes: "Hi", votes: 2, tags: ["a", "b"], items: [Item(id: "1", name: "One")])
    let doc = try document(model)
    #expect(try doc.change { try $0.encode(model) }.event.isEmpty)
}

@Test func aSmallDifferenceMakesASmallEdit() throws {
    var model = Model(notes: "Hello world", tags: ["a", "b", "c"], items: [Item(id: "1", name: "One")])
    let doc = try document(model)
    model.notes.value = "Hello big world"
    model.tags.insert("z", at: 0)
    model.items.insert(Item(id: "2", name: "Two"), at: 0)
    model.items[1].name = "Uno"
    let patches = try doc.change { try $0.encode(model) }.event.patches()
    let actions = patches.map(\.action)
    // The new item is one insertion and its two fields.
    #expect(patches.count == 6)
    #expect(actions.contains(.insertText("big ", at: 6, marks: [:])))
    #expect(actions.contains(.insert([.scalar(.string("z"))], at: 0)))
    #expect(actions.contains(.set(.key("name"), .scalar(.string("Uno")))))
    #expect(try doc.snapshot.decode(Model.self) == model)
}

@Test func editsFromTwoCopiesMerge() throws {
    var base = Model(notes: "Hello", votes: 1, tags: ["b"], items: [Item(id: "1", name: "One")])
    let doc = try document(base)
    let other = doc.snapshot.fork()
    var theirs = base
    theirs.notes.value = "Hello there"
    theirs.votes += 3
    theirs.tags = ["a", "b"]
    theirs.items[0].name = "Uno"
    try other.change { try $0.encode(theirs) }
    base.notes.value = "Oh, Hello"
    base.votes -= 1
    base.tags = ["b", "c"]
    base.items.insert(Item(id: "0", name: "Zero"), at: 0)
    try doc.change { try $0.encode(base) }

    try doc.merge(other.snapshot)
    #expect(try doc.snapshot.decode(Model.self) == Model(
        notes: "Oh, Hello there", votes: 3, tags: ["a", "b", "c"],
        items: [Item(id: "0", name: "Zero"), Item(id: "1", name: "Uno")]
    ))
}

@Test func aValueFromAnEarlierVersionKeepsLaterChanges() throws {
    let author = AuthorID(uuid: UUID())
    let doc = Document(author: author)
    try doc.change { try $0.encode(Model(notes: "Hello", votes: 1)) }
    let heads = doc.heads
    var mine = try doc.snapshot.decode(Model.self)

    let other = doc.snapshot.fork()
    try other.change { try $0.encode(Model(title: "Theirs", notes: "Hello there", votes: 5)) }
    try doc.merge(other.snapshot)

    mine.notes.value = "Oh, Hello"
    mine.votes += 1
    let change = try doc.encode(mine, changedFrom: heads, message: "Mine")
    #expect(try doc.snapshot.decode(Model.self) == Model(title: "Theirs", notes: "Oh, Hello there", votes: 6))
    #expect(change.origin == .local)
    let recorded = try #require(try change.snapshot.changes(since: change.before).first)
    #expect(recorded.message == "Mine" && recorded.author == author)

    mine = try doc.snapshot.decode()
    mine.title = "Now"
    try doc.encode(mine, changedFrom: doc.heads)
    #expect(try doc.snapshot.decode(Model.self) == mine)
}

/// Each person decodes the model, edits one property and encodes the whole of it.
@Test func editsToDifferentPropertiesBothSurvive() throws {
    let base = Model(notes: "Hello", votes: 1, tags: ["b"], items: [Item(id: "1", name: "One")])
    let edits: [@Sendable (inout Model) -> Void] = [
        { $0.title = "Holiday" }, { $0.notes.value = "Hello there" }, { $0.votes += 2 },
        { $0.tags = ["a", "b"] }, { $0.items[0].name = "Uno" },
        { $0.items.append(Item(id: "2", name: "Two")) },
    ]
    for (first, mine) in edits.enumerated() {
        for (second, theirs) in edits.enumerated() where first != second {
            var (myModel, theirModel, both) = (base, base, base)
            mine(&myModel)
            theirs(&theirModel)
            theirs(&both)
            mine(&both)

            let doc = try document(base)
            let start = doc.heads
            let other = doc.snapshot.fork()
            try other.change { try $0.encode(theirModel) }
            // One way merges two copies. The other encodes a value from before the merge.
            let stale = doc.snapshot.fork()
            try stale.merge(other.snapshot)
            try stale.encode(myModel, changedFrom: start)
            try doc.change { try $0.encode(myModel) }
            try doc.merge(other.snapshot)
            for result in [doc, stale, try Document(doc.save())] {
                #expect(try result.snapshot.decode(Model.self) == both, "Edits \(first) and \(second)")
            }
        }
    }
}

@Test func missingFieldsAreRemoved() throws {
    struct Optionals: Codable, Equatable { var a: Int?; var b: Int? }
    let doc = Document()
    try doc.change { try $0.encode(Optionals(a: 1, b: 2)) }
    try doc.change { try $0.encode(Optionals(a: 1)) }
    #expect(try doc.snapshot.contents() == ["a": 1])
    #expect(try doc.snapshot.decode(Optionals.self) == Optionals(a: 1))
}

@Test func listsMatchAnyNewValue() throws {
    var random = SystemRandomNumberGenerator()
    let doc = Document()
    for _ in 0 ..< 300 {
        var ids = Set<Int>()
        let model = Model(
            tags: (0 ..< Int.random(in: 0 ... 8, using: &random)).map { _ in String(Int.random(in: 0 ... 5)) },
            items: (0 ..< Int.random(in: 0 ... 8, using: &random)).compactMap { _ in
                let id = Int.random(in: 0 ... 9)
                return ids.insert(id).inserted ? Item(id: String(id), name: String(Int.random(in: 0 ... 2))) : nil
            }
        )
        try doc.change { try $0.encode(model) }
        #expect(try doc.snapshot.decode(Model.self) == model)
    }
}

@Test func typeChangesNeedPermission() throws {
    struct Strings: Codable { var a = "1"; var list = ["Hello"] }
    struct Texts: Codable { var a = "1"; var list: [AutomergeText] = ["Hello"] }
    struct Numbers: Codable { var a = 1; var list = ["Hello"] }
    let doc = Document()
    try doc.change { try $0.encode(Strings()) }
    let before = doc.heads
    #expect(throws: TypeChangeError(path: ["list"])) { try doc.change { try $0.encode(["list": 1]) } }
    #expect(throws: TypeChangeError(path: ["a"])) {
        try doc.change { try $0.encode(Numbers(), typeChanges: .none) }
    }
    #expect(doc.heads == before)
    try doc.change { try $0.encode(Numbers()) }
    #expect(try doc.snapshot["a"] == .scalar(.int(1)))
    try doc.change { try $0.encode(["list": 1], typeChanges: .all) }
    #expect(try doc.snapshot.contents() == ["list": 1])
    // A list can lose one element and gain another, whatever their types.
    let list = Document()
    try list.change { try $0.encode(Strings()) }
    try list.change { try $0.encode(Texts(), typeChanges: .none) }
    #expect(try list.snapshot.contents() == ["a": "1", "list": [.text("Hello")]])
}

@Test func aFailureLeavesEarlierEdits() throws {
    let doc = Document()
    try doc.change { edit in
        try edit.set("a", to: [1])
        #expect(throws: TypeChangeError.self) { try edit.encode(["b": "2", "a": "1"]) }
    }
    #expect(try doc.snapshot.contents() == ["a": [1]])
}

@Test func encodesAndDecodesPartOfADocument() throws {
    let doc = Document()
    let list = try doc.change { edit in
        let list = try edit.makeList("items", [["id": "1", "name": "One"]])
        try edit.encode(Item(id: "2", name: "Two"), at: 0, in: list)
        try edit.encode("Notes" as AutomergeText, to: "notes")
        try edit.encode(4, to: "count")
        #expect(throws: AutomergeError.indexOutOfRange) { try edit.encode(1, at: 1, in: list) }
        #expect(throws: EncodingError.self) { try edit.encode([1, 2]) }
        return list
    }.result
    let snapshot = doc.snapshot
    #expect(try snapshot.decode(Item.self, at: 0, in: list) == Item(id: "2", name: "Two"))
    #expect(try snapshot.decode(AutomergeText.self, from: "notes") == "Notes")
    #expect(try snapshot.decode(Double.self, from: "count") == 4)
    #expect(try snapshot.decode(UInt8.self, from: "count") == 4)
    #expect(try snapshot.decode(Int?.self, from: "missing") == nil)
    #expect(throws: DecodingError.self) { try snapshot.decode(Int.self, from: "missing") }
    #expect(throws: DecodingError.self) { try snapshot.decode(String.self, from: "count") }
    #expect(throws: DecodingError.self) { try snapshot.decode([Int].self, from: "count") }
    #expect(throws: DecodingError.self) { try snapshot.decode(String.self, from: "notes") }
}

@Test func decodingErrorsSayWhere() throws {
    struct Wrong: Codable { struct Item: Codable { var name: Int }; var items: [Item] }
    let doc = try document(Model(items: [Item(id: "1", name: "One")]))
    do {
        _ = try doc.snapshot.decode(Wrong.self)
        Issue.record("Expected an error")
    } catch let DecodingError.typeMismatch(_, context) {
        #expect(context.codingPath.map(\.stringValue) == ["items", "0", "name"])
    }
}

@Test func numbersThatDontFitThrow() throws {
    #expect(throws: DecodingError.self) { try AutomergeValue.int(300).decode(UInt8.self) }
    #expect(throws: DecodingError.self) { try AutomergeValue.int(-1).decode(UInt.self) }
    #expect(try AutomergeValue(encoding: Double.nan).decode(Double.self).isNaN)
}

@Test func dictionariesAndNestedModels() throws {
    let doc = Document()
    try doc.change { try $0.encode(Samples.layered) }
    #expect(try doc.snapshot.decode(ExampleModel.self) == Samples.layered)
    let numbers = Document()
    try numbers.change { try $0.encode([1: "one", 2: "two"]) }
    #expect(try numbers.snapshot.decode([Int: String].self) == [1: "one", 2: "two"])
    try numbers.change { try $0.encode([String: Int]()) }
    #expect(try numbers.snapshot.decode([String: Int].self).isEmpty)
}

private class Animal: Codable {
    var name = "Fido"
}

private final class Dog: Animal {
    var tricks = ["sit"]
    private enum CodingKeys: CodingKey { case tricks }

    override init() { super.init() }
    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tricks = try container.decode([String].self, forKey: .tricks)
        try super.init(from: container.superDecoder())
    }

    override func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tricks, forKey: .tricks)
        try super.encode(to: container.superEncoder())
    }
}

@Test func superclassesHaveTheirOwnMap() throws {
    let value = try AutomergeValue(encoding: Dog())
    #expect(value == ["tricks": ["sit"], "super": ["name": "Fido"]])
    #expect(try value.decode(Dog.self).name == "Fido")
}

@Test func otherCodersSeePlainValues() throws {
    let data = try JSONEncoder().encode(["a": AutomergeText("Hi")])
    #expect(String(decoding: data, as: UTF8.self) == #"{"a":"Hi"}"#)
    #expect(try JSONDecoder().decode([Counter].self, from: Data("[3]".utf8)) == [3])
}

/// `codable-0.13.0-thinki.1.automerge` was written by the encoder in that release.
@Test func readsWhatTheEarlierEncoderWrote() throws {
    enum Kind: Codable, Equatable { case a(Int), b(Item) }
    struct Old: Codable, Equatable {
        var title = "Trip"
        var notes: AutomergeText = "Hello"
        var votes: Counter = 3
        var tags = ["a", "b"]
        var items = [Item(id: "1", name: "One")]
        var date = Date(timeIntervalSince1970: 1)
        var data = Data([1, 2])
        var url = [URL(string: "http://url.com")!]
        var kind = Kind.b(Item(id: "2", name: "Two"))
    }
    let url = try #require(Bundle.module.url(
        forResource: "codable-0.13.0-thinki.1", withExtension: "automerge", subdirectory: "Fixtures"
    ))
    let doc = try Document(Data(contentsOf: url))
    #expect(try doc.snapshot.decode(Old.self) == Old())
    // Encoding the same value makes no edits, so both encoders store it the same way.
    #expect(try doc.change { try $0.encode(Old()) }.event.isEmpty)
}

@Test func datesInListsMerge() throws {
    let base = Date(timeIntervalSince1970: 1_700_000_000.123_456_7)
    let dates = [base, base + 1, base + 2]
    let doc = Document()
    try doc.change { try $0.encode(["dates": dates]) }
    #expect(try doc.change { try $0.encode(["dates": dates]) }.event.isEmpty)
    let other = doc.snapshot.fork()
    try doc.change { try $0.encode(["dates": [base - 1] + dates]) }
    try other.change { try $0.encode(["dates": [base - 2] + dates]) }
    try doc.merge(other.snapshot)
    let merged = try #require(try doc.snapshot.decode([String: [Date]].self)["dates"])
    #expect(merged.map { Int(($0.timeIntervalSince(base)).rounded()) }.sorted() == [-2, -1, 0, 1, 2])
}

@Test func longListsKeepOtherPeoplesEdits() throws {
    for count in [100, 2500] {
        var items = (0 ..< count).map { Item(id: String($0), name: "Item") }
        let doc = Document()
        try doc.change { try $0.encode(["items": items]) }
        let other = doc.snapshot.fork()
        var theirs = items
        theirs[count / 2].name = "Renamed"
        try other.change { try $0.encode(["items": theirs]) }
        items.insert(Item(id: "first", name: "Item"), at: 0)
        items.swapAt(10, 11)
        items.append(Item(id: "last", name: "Item"))
        #expect(try doc.change { try $0.encode(["items": items]) }.event.patches().count < 20)
        #expect(try doc.snapshot.decode([String: [Item]].self) == ["items": items])
        try doc.merge(other.snapshot)
        items[count / 2 + 1].name = "Renamed"
        #expect(try doc.snapshot.decode([String: [Item]].self) == ["items": items])
    }
}

@Test func longListsMatchAnyNewValue() throws {
    let doc = Document()
    for _ in 0 ..< 2 {
        // Too long for the full comparison, with some values in both lists, moved, repeated or missing.
        let values = (0 ..< 2200).map { _ in Int.random(in: 0 ..< 4000) }
        try doc.change { try $0.encode(["list": values]) }
        #expect(try doc.snapshot.decode([String: [Int]].self) == ["list": values])
    }
}

@Test func listsOfMixedTypesCanChangeOrder() throws {
    let doc = Document()
    let list = try doc.change { try $0.makeList("list", ["a", ["k": 1]]) }.result
    enum Element: Codable, Equatable {
        case string(String), map([String: Int])
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) { self = .string(string) } else {
                self = try .map(container.decode([String: Int].self))
            }
        }
        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .string(string): try container.encode(string)
            case let .map(map): try container.encode(map)
            }
        }
    }
    for value: [Element] in [[.map(["k": 1]), .string("a")], [.map(["k": 2])], [.string("b")]] {
        try doc.change { try $0.encode(value, to: "list") }
        #expect(try doc.snapshot.decode([Element].self, from: "list") == value)
    }
    #expect(try doc.snapshot["list"] == .list(list))
}

@Test func countersFarApartDontCrash() throws {
    let doc = Document()
    try doc.change { try $0.set("votes", to: .counter(.min)) }
    try doc.change { try $0.encode(["votes": Counter(1)]) }
    #expect(try doc.snapshot["votes"] == .scalar(.counter(1)))
}

/// The two keys are equal in Swift but not in Automerge, so the old one has to go.
@Test func encodingReplacesAnEquivalentKey() throws {
    let document = Document()
    try document.change { try $0.set("e\u{301}", to: 1) }
    try document.change { try $0.encode(["é": 2]) }
    #expect(try document.snapshot.keys().map { Array($0.utf8) } == [Array("é".utf8)])
    #expect(try document.snapshot.decode([String: Int].self) == ["é": 2])
}
