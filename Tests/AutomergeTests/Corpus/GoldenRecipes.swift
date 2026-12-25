import Automerge
import Foundation
import Testing

/// The documents in the golden corpus, and how to build each one from the Swift API.
///
/// Recipes pin every actor and change timestamp, so building one twice produces the same bytes. That
/// lets the tests check both directions: the checked-in bytes still load to the expected contents, and
/// building the document today still saves to the checked-in bytes.
///
/// Don't change an existing recipe: its checked-in bytes are what older versions of this package saved,
/// and loading them is part of what the corpus tests. Add a new recipe instead.
struct GoldenRecipe: Sendable, CustomTestStringConvertible {
    let name: String
    let build: @Sendable () throws -> Document

    var testDescription: String { name }

    static let all: [GoldenRecipe] = [
        GoldenRecipe(name: "scalars", build: scalars),
        GoldenRecipe(name: "nested", build: nested),
        GoldenRecipe(name: "text", build: text),
        GoldenRecipe(name: "conflicts", build: conflicts),
        GoldenRecipe(name: "history", build: history),
    ]
}

private func actor(_ byte: UInt8) -> ActorID {
    ActorID(data: Data(repeating: byte, count: 16))!
}

/// 2024-01-01T00:00:00Z, in seconds.
private let baseTime: TimeInterval = 1_704_067_200

private func time(_ offset: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: baseTime + offset)
}

/// One key for every scalar type, including the edges of each numeric range.
@Sendable private func scalars() throws -> Document {
    let doc = Document()
    try doc.setActor(actor(0xA1))
    let values: [(String, ScalarValue)] = [
        ("str", .string("Hello 🇬🇧👨‍👨‍👧‍👦😀 e\u{301}")),
        ("str_empty", .string("")),
        ("str_escapes", .string("quote \" backslash \\ newline \n tab \t nul \u{0}")),
        ("int_min", .int(.min)),
        ("int_max", .int(.max)),
        ("int_zero", .int(0)),
        ("int_negative", .int(-4)),
        ("uint_max", .uint(.max)),
        ("uint_zero", .uint(0)),
        ("f64_pi", .double(3.14159267)),
        ("f64_negative_zero", .double(-0.0)),
        ("f64_infinity", .double(.infinity)),
        ("f64_negative_infinity", .double(-.infinity)),
        ("f64_nan", .double(.nan)),
        ("f64_subnormal", .double(.leastNonzeroMagnitude)),
        ("f64_max", .double(.greatestFiniteMagnitude)),
        ("bool_true", .bool(true)),
        ("bool_false", .bool(false)),
        ("null", .null),
        ("bytes", .bytes(Data([0x85, 0x6F, 0x4A, 0x83]))),
        ("bytes_empty", .bytes(Data())),
        ("timestamp", .timestamp(Date(timeIntervalSince1970: -905_182_979))),
        ("timestamp_epoch", .timestamp(Date(timeIntervalSince1970: 0))),
        ("counter", .counter(10)),
    ]
    try doc.change(message: "scalars", at: time()) { edit in
        for (key, value) in values {
            try edit.set(key, to: .scalar(value))
        }
    }
    try doc.change(message: "increment the counter", at: time(60)) { edit in
        try edit.increment("counter", by: 5)
        try edit.increment("counter", by: -8)
    }
    return doc
}

/// Maps, lists and text nested inside each other, including empty ones, and deletions from each.
@Sendable private func nested() throws -> Document {
    let doc = Document()
    try doc.setActor(actor(0xB2))
    let (config, items) = try doc.change(message: "build", at: time()) { edit in
        let config = try edit.makeMap("config")
        try edit.set("name", to: "corpus", in: config)
        try edit.set("removed", to: true, in: config)
        let items = try edit.makeList("items", ["alpha", "beta", "gamma", "delta"], in: config)
        let item = try edit.insertMap(at: 2, in: items)
        try edit.set("id", to: .uint(7), in: item)
        let tags = try edit.makeList("tags", in: item)
        try edit.append("x", to: tags)
        let inner = try edit.insertList(at: 1, in: tags)
        try edit.append(1, to: inner)
        try edit.append(.null, to: inner)
        _ = try edit.makeText("note", "nested text", in: item)
        _ = try edit.makeMap("empty_map")
        _ = try edit.makeList("empty_list")
        _ = try edit.makeText("empty_text")
        return (config, items)
    }.result

    try doc.change(message: "edit", at: time(60)) { edit in
        try edit.remove("removed", from: config)
        try edit.remove(at: 1, from: items)
        try edit.replace(3..<4, with: [.string("epsilon"), .int(-1)], in: items)
        try edit.set(at: 0, to: "ALPHA", in: items)
    }
    return doc
}

/// Text with multi-scalar grapheme clusters, edits in the middle, and marks of each expand kind,
/// one of them removed again.
@Sendable private func text() throws -> Document {
    let doc = Document()
    try doc.setActor(actor(0xC3))
    let text = try doc.change(message: "write", at: time()) { edit in
        try edit.makeText("text", "Hello 🇬🇧 world 👨‍👨‍👧‍👦!")
    }.result

    try doc.change(message: "edit and mark", at: time(60)) { edit in
        // Replace "world" with "wide wo\u{301}rld" (combining acute accent).
        try edit.replace(9..<14, with: "wide wo\u{301}rld", in: text)
        try edit.insert("¡", at: 0, in: text)
        try edit.mark(1..<6, name: "bold", value: .bool(true), expand: .none, in: text)
        try edit.mark(7..<9, name: "flag", value: .string("GB"), expand: .both, in: text)
        try edit.mark(10..<14, name: "italic", value: .bool(true), expand: .before, in: text)
        try edit.mark(15..<21, name: "link", value: .string("https://automerge.org/"), expand: .after, in: text)
        try edit.mark(1..<4, name: "size", value: .int(12), expand: .none, in: text)
    }

    try doc.change(message: "unmark and update", at: time(120)) { edit in
        try edit.mark(1..<4, name: "size", value: .null, expand: .none, in: text)
        try edit.update(text, to: "¡Hello 🇬🇧 wide wo\u{301}rld 👨‍👨‍👧‍👦!?")
    }
    return doc
}

/// Two actors making concurrent, conflicting changes that are then merged.
@Sendable private func conflicts() throws -> Document {
    let doc = Document()
    try doc.setActor(actor(0xD4))
    let (list, doomed, text) = try doc.change(message: "base", at: time()) { edit in
        try edit.set("title", to: "base")
        try edit.set("count", to: .counter(0))
        let list = try edit.makeList("list", ["first"])
        let doomed = try edit.makeMap("doomed")
        try edit.set("value", to: 1, in: doomed)
        let text = try edit.makeText("text", "ab")
        return (list, doomed, text)
    }.result

    let other = doc.snapshot.fork()
    try other.setActor(actor(0xE5))

    try doc.change(message: "D4 edits", at: time(60)) { edit in
        // The same key set to different values and types.
        try edit.set("title", to: "from D4")
        // Concurrent increments add up.
        try edit.increment("count", by: 3)
        // Inserts at the same index both survive, in a deterministic order.
        try edit.insert("from D4", at: 1, in: list)
        // The same list element set to different values.
        try edit.set(at: 0, to: "first from D4", in: list)
        // A deleted map racing an edit inside it.
        try edit.remove("doomed")
        // Concurrent text inserts at the same position.
        try edit.insert("D", at: 1, in: text)
        // A key only one side creates, set to an object on one side and a scalar on the other.
        _ = try edit.makeMap("shape")
    }
    try other.change(message: "E5 edits", at: time(61)) { edit in
        try edit.set("title", to: 42)
        try edit.increment("count", by: 4)
        try edit.insert("from E5", at: 1, in: list)
        try edit.set(at: 0, to: "first from E5", in: list)
        try edit.set("value", to: 2, in: doomed)
        try edit.insert("E", at: 1, in: text)
        try edit.set("shape", to: "circle")
    }

    try doc.merge(other.snapshot)
    return doc
}

/// A linear history of commits with and without messages, overwriting and deleting the same key.
@Sendable private func history() throws -> Document {
    let doc = Document()
    try doc.setActor(actor(0xF6))
    try doc.change(message: "create", at: time()) { try $0.set("status", to: "draft") }
    try doc.change(at: time(3600)) { try $0.set("status", to: "review") }
    try doc.change(message: "", at: time(7200)) { edit in
        try edit.set("status", to: "published")
        try edit.set("temporary", to: true)
    }
    try doc.change(message: "remove temporary 🗑️", at: time(86400)) { try $0.remove("temporary") }
    return doc
}
