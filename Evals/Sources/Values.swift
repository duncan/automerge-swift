import Automerge
import Foundation

typealias JSON = [String: Any]

struct Invalid: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func required<T>(_ value: T?, _ message: String = "Invalid field") throws -> T {
    guard let value else { throw Invalid(message) }
    return value
}

extension Data {
    init(hex: String) throws {
        let bytes = Array(hex.utf8)
        guard bytes.count.isMultiple(of: 2) else { throw Invalid("Odd hex length") }
        self.init(capacity: bytes.count / 2)
        for i in stride(from: 0, to: bytes.count, by: 2) {
            let pair = String(decoding: bytes[i...i + 1], as: UTF8.self)
            append(try required(UInt8(pair, radix: 16), "Invalid hex"))
        }
    }

    var hex: String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }
}

extension ScalarValue {
    init(tag: String, payload: Any) throws {
        let s = payload as? String ?? ""
        switch tag {
        case "null": self = .null
        case "bool": self = .bool(try required(payload as? Bool))
        case "str": self = .string(try required(payload as? String))
        case "int": self = .int(try required(Int64(s)))
        case "uint": self = .uint(try required(UInt64(s)))
        case "counter": self = .counter(try required(Int64(s)))
        case "bytes": self = .bytes(try Data(hex: s))
        case "f64": self = .double(Double(bitPattern: try required(UInt64(s, radix: 16))))
        case "time":
            let ms = try required(Int64(s))
            self = .timestamp(Date(timeIntervalSince1970: Double(ms) / 1000))
        default: throw Invalid("Unsupported scalar \(tag)")
        }
    }

    func tagged() throws -> JSON {
        switch self {
        case .null: return ["null": NSNull()]
        case .bool(let b): return ["bool": b]
        case .string(let s): return ["str": s]
        case .int(let i): return ["int": String(i)]
        case .uint(let u): return ["uint": String(u)]
        case .double(let n): return ["f64": String(format: "%016llx", n.bitPattern)]
        case .counter(let i): return ["counter": String(i)]
        case .timestamp(let date):
            let ms = (date.timeIntervalSince1970 * 1000).rounded()
            return ["time": String(try required(Int64(exactly: ms), "Timestamp out of range"))]
        case .bytes(let bytes): return ["bytes": bytes.hex]
        case .unknown: throw Invalid("Unknown scalar")
        }
    }
}

extension TextEncoding {
    init(unit: Any?) throws {
        switch unit as? String {
        case nil: self = .unicodeScalar
        case "utf8": self = .utf8
        case "utf16": self = .utf16
        case "grapheme": self = .graphemeCluster
        default: throw Invalid("Unknown unit")
        }
    }

    var unit: String {
        switch self {
        case .unicodeScalar: return "scalar"
        case .utf8: return "utf8"
        case .utf16: return "utf16"
        case .graphemeCluster: return "grapheme"
        }
    }
}

extension MarkExpansion {
    init(named name: Any?) throws {
        switch name as? String {
        case "before": self = .before
        case "after": self = .after
        case "both": self = .both
        case "none": self = .none
        default: throw Invalid("Unknown expand")
        }
    }
}

// The contents of a block, which can nest.
extension AutomergeValue {
    init(tagged item: Any) throws {
        guard let (tag, payload) = (item as? JSON)?.first else { throw Invalid("Expected tagged value") }
        switch tag {
        case "map": self = .map(try required(payload as? JSON).mapValues(AutomergeValue.init(tagged:)))
        case "list": self = .list(try required(payload as? [Any]).map(AutomergeValue.init(tagged:)))
        case "text": self = .text(try required(payload as? String))
        default: self = .scalar(try ScalarValue(tag: tag, payload: payload))
        }
    }

    func tagged() throws -> JSON {
        switch self {
        case .map(let map): return ["map": try map.mapValues { try $0.tagged() }]
        case .list(let list): return ["list": try list.map { try $0.tagged() }]
        case .text(let text): return ["text": text]
        case .scalar(let scalar): return try scalar.tagged()
        }
    }
}

extension Span {
    init(tagged item: JSON) throws {
        if let block = item["block"] as? JSON {
            self = .block(try block.mapValues(AutomergeValue.init(tagged:)))
            return
        }
        let marks = try (item["marks"] as? JSON ?? [:]).mapValues { mark -> ScalarValue in
            guard let (tag, payload) = (mark as? JSON)?.first else { throw Invalid("Expected tagged value") }
            return try ScalarValue(tag: tag, payload: payload)
        }
        self = .text(try required(item["text"] as? String), marks: marks)
    }

    func tagged() throws -> JSON {
        switch self {
        case .block(let block): return ["block": try block.mapValues { try $0.tagged() }]
        case .text(let text, let marks) where marks.isEmpty: return ["text": text]
        case .text(let text, let marks): return ["text": text, "marks": try marks.mapValues { try $0.tagged() }]
        }
    }
}

// An object that a path leads to.
enum Container {
    case map(MapID), list(ListID), text(TextID)

    init(_ value: Value?) throws {
        switch value {
        case .map(let id): self = .map(id)
        case .list(let id): self = .list(id)
        case .text(let id): self = .text(id)
        default: throw Invalid("Expected object")
        }
    }
}

func props(_ path: Any?) throws -> [Prop] {
    try required(path as? [Any], "Missing path").map { part in
        if let key = part as? String { return .key(key) }
        return .index(try required(part as? Int, "Invalid index"))
    }
}

extension DocumentReader where Self: ~Copyable {
    func read(_ prop: Prop, in object: Container) throws -> Value? {
        switch (object, prop) {
        case (.map(let map), .key(let key)): return try self[key, in: map]
        case (.list(let list), .index(let i)): return try self[i, in: list]
        case (.text(let text), .index(let i)): return try self[i, in: text]
        default: throw Invalid("Wrong property \(prop)")
        }
    }

    func object(_ path: some Sequence<Prop>) throws -> Container {
        var object = Container.map(.root)
        for prop in path { object = try Container(read(prop, in: object)) }
        return object
    }
}

extension Transaction {
    mutating func edit(_ mutation: [Any]) throws {
        guard mutation.count >= 2, let action = mutation[0] as? String else { throw Invalid("Invalid mutation") }
        let path = try props(mutation[1])
        guard let prop = path.last else { throw Invalid("Invalid mutation") }
        switch action {
        case "del":
            switch (try object(path.dropLast()), prop) {
            case (.map(let map), .key(let key)): try remove(key, from: map)
            case (.list(let list), .index(let i)): try remove(at: i, from: list)
            default: throw Invalid("Invalid deletion")
            }
        case "inc":
            let delta = try required((mutation.last as? String).flatMap(Int64.init))
            switch (try object(path.dropLast()), prop) {
            case (.map(let map), .key(let key)): try increment(key, by: delta, in: map)
            case (.list(let list), .index(let i)): try increment(at: i, by: delta, in: list)
            default: throw Invalid("Invalid increment")
            }
        case "splice":
            guard mutation.count == 5, case .text(let text) = try object(path),
                let start = mutation[2] as? Int, let count = mutation[3] as? Int, count >= 0,
                let value = mutation[4] as? String
            else { throw Invalid("Invalid text splice") }
            try replace(start..<start + count, with: value, in: text)
        case "mark", "unmark", "splitBlock", "replaceBlock", "joinBlock", "updateSpans":
            guard case .text(let text) = try object(path) else { throw Invalid("Expected text") }
            try editRichText(text, action, Array(mutation.dropFirst(2)))
        case "put", "insert":
            let value = try AutomergeValue(tagged: required(mutation.last))
            switch (try object(path.dropLast()), prop) {
            case (.map(let map), .key(let key)): try set(key, to: value, in: map)
            case (.list(let list), .index(let i)) where action == "insert": try insert(value, at: i, in: list)
            case (.list(let list), .index(let i)): try set(at: i, to: value, in: list)
            default: throw Invalid("Invalid value")
            }
        default: throw Invalid("Unknown mutation \(action)")
        }
    }

    private mutating func editRichText(_ text: TextID, _ action: String, _ fields: [Any]) throws {
        if action == "updateSpans" {
            guard fields.count == 2, let spans = fields[0] as? [JSON], let expand = fields[1] as? JSON else {
                throw Invalid("Invalid spans")
            }
            return try update(
                text,
                to: spans.map(Span.init(tagged:)),
                expand: MarkExpansion(named: expand["default"]),
                expandByMark: (expand["marks"] as? JSON ?? [:]).mapValues(MarkExpansion.init(named:))
            )
        }
        let start = try required(fields.first as? Int, "Invalid index")
        switch action {
        case "joinBlock": try removeBlock(at: start, from: text)
        case "splitBlock", "replaceBlock":
            let block = try required(fields.last as? JSON).mapValues(AutomergeValue.init(tagged:))
            if action == "splitBlock" {
                _ = try insertBlock(block, at: start, in: text)
            } else {
                _ = try replaceBlock(at: start, with: block, in: text)
            }
        default:
            guard fields.count >= 4, let end = fields[1] as? Int, end >= start, let name = fields[2] as? String
            else { throw Invalid("Invalid mark") }
            let expand = try MarkExpansion(named: fields.last)
            if action == "unmark" {
                try unmark(start..<end, name: name, expand: expand, in: text)
            } else if case .scalar(let value) = try AutomergeValue(tagged: fields[3]) {
                try mark(start..<end, name: name, value: value, expand: expand, in: text)
            } else {
                throw Invalid("Expected scalar mark")
            }
        }
    }
}
