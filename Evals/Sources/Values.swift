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
        case "null": self = .Null
        case "bool": self = .Boolean(try required(payload as? Bool))
        case "str": self = .String(try required(payload as? String))
        case "int": self = .Int(try required(Int64(s)))
        case "uint": self = .Uint(try required(UInt64(s)))
        case "counter": self = .Counter(try required(Int64(s)))
        case "bytes": self = .Bytes(try Data(hex: s))
        case "f64": self = .F64(Double(bitPattern: try required(UInt64(s, radix: 16))))
        case "time":
            let ms = try required(Int64(s))
            // ScalarValue truncates Date to milliseconds. If floating-point conversion
            // crossed the boundary, choose a point inside the requested millisecond.
            var date = Date(timeIntervalSince1970: Double(ms) / 1000)
            func encodedMilliseconds(_ date: Date) -> Int64? {
                Int64(exactly: (date.timeIntervalSince1970 * 1000).rounded(.towardZero))
            }
            if encodedMilliseconds(date) != ms {
                date = Date(timeIntervalSince1970: (Double(ms) + (ms < 0 ? -0.5 : 0.5)) / 1000)
            }
            guard encodedMilliseconds(date) == ms else { throw Invalid("Lossy Date conversion: \(ms)") }
            self = .Timestamp(date)
        default: throw Invalid("Unsupported scalar \(tag)")
        }
    }

    func tagged() throws -> JSON {
        switch self {
        case .Null: return ["null": NSNull()]
        case .Boolean(let b): return ["bool": b]
        case .String(let s): return ["str": s]
        case .Int(let i): return ["int": Swift.String(i)]
        case .Uint(let u): return ["uint": Swift.String(u)]
        case .F64(let n): return ["f64": Swift.String(format: "%016llx", n.bitPattern)]
        case .Counter(let i): return ["counter": Swift.String(i)]
        case .Timestamp(let date):
            let ms = (date.timeIntervalSince1970 * 1000).rounded()
            return ["time": Swift.String(try required(Int64(exactly: ms), "Timestamp out of range"))]
        case .Bytes(let bytes): return ["bytes": bytes.hex]
        case .Unknown: throw Invalid("Unknown scalar")
        }
    }
}

extension ExpandMark {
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
        case "map": self = .dict(try required(payload as? JSON).mapValues(AutomergeValue.init(tagged:)))
        case "list": self = .array(try required(payload as? [Any]).map(AutomergeValue.init(tagged:)))
        case "text": self = .text(try required(payload as? String))
        default: self = .scalar(try ScalarValue(tag: tag, payload: payload))
        }
    }

    func tagged() throws -> JSON {
        switch self {
        case .dict(let map): return ["map": try map.mapValues { try $0.tagged() }]
        case .array(let list): return ["list": try list.map { try $0.tagged() }]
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

extension Document {
    func read(_ obj: ObjId, _ prop: Prop) throws -> Value {
        let value: Value?
        switch prop {
        case .Key(let key): value = try get(obj: obj, key: key)
        case .Index(let i): value = try get(obj: obj, index: i)
        }
        return try required(value, "Missing property \(prop)")
    }

    // Follow a path to a list or text, as it was at the given heads.
    func sequence(_ path: Any?, at heads: Set<ChangeHash>?) throws -> ObjId {
        var obj = ObjId.ROOT
        for part in try required(path as? [Any], "Missing path") {
            let value: Value?
            if let key = part as? String {
                value = try heads.map { try getAt(obj: obj, key: key, heads: $0) } ?? get(obj: obj, key: key)
            } else {
                let i = try required(part as? UInt64, "Invalid index")
                value = try heads.map { try getAt(obj: obj, index: i, heads: $0) } ?? get(obj: obj, index: i)
            }
            guard case .Object(let child, _) = value else { throw Invalid("Expected object") }
            obj = child
        }
        return obj
    }

    func edit(_ mutation: [Any]) throws {
        guard mutation.count >= 2, let action = mutation[0] as? String,
            let path = mutation[1] as? [Any], !path.isEmpty
        else { throw Invalid("Invalid mutation") }
        let props = try path.map { part -> Prop in
            if let key = part as? String { return .Key(key) }
            return .Index(try required(part as? UInt64, "Invalid index"))
        }
        var obj = ObjId.ROOT
        for prop in props.dropLast() {
            guard case .Object(let child, _) = try read(obj, prop) else { throw Invalid("Expected object") }
            obj = child
        }
        let prop = try required(props.last)
        switch action {
        case "del":
            switch prop {
            case .Key(let key): try delete(obj: obj, key: key)
            case .Index(let i): try delete(obj: obj, index: i)
            }
        case "inc":
            let delta = try required((mutation.last as? String).flatMap(Int64.init))
            switch prop {
            case .Key(let key): try increment(obj: obj, key: key, by: delta)
            case .Index(let i): try increment(obj: obj, index: i, by: delta)
            }
        case "splice":
            guard mutation.count == 5, case .Object(let text, .Text) = try read(obj, prop),
                let start = mutation[2] as? UInt64, let count = mutation[3] as? Int64,
                let value = mutation[4] as? String
            else { throw Invalid("Invalid text splice") }
            try spliceText(obj: text, start: start, delete: count, value: value)
        case "mark", "unmark", "splitBlock", "joinBlock", "updateSpans":
            guard case .Object(let text, .Text) = try read(obj, prop) else { throw Invalid("Expected text") }
            try editRichText(text, action, Array(mutation.dropFirst(2)))
        case "put", "insert":
            guard let item = mutation.last as? JSON, let (tag, payload) = item.first else {
                throw Invalid("Expected tagged value")
            }
            let insert = action == "insert"
            if let kind = ["list": ObjType.List, "map": .Map, "text": .Text][tag] {
                let child: ObjId
                switch prop {
                case .Key(let key): child = try putObject(obj: obj, key: key, ty: kind)
                case .Index(let i) where insert: child = try insertObject(obj: obj, index: i, ty: kind)
                case .Index(let i): child = try putObject(obj: obj, index: i, ty: kind)
                }
                if let text = payload as? String, !text.isEmpty {
                    try spliceText(obj: child, start: 0, delete: 0, value: text)
                }
            } else {
                let value = try ScalarValue(tag: tag, payload: payload)
                switch prop {
                case .Key(let key): try put(obj: obj, key: key, value: value)
                case .Index(let i) where insert: try self.insert(obj: obj, index: i, value: value)
                case .Index(let i): try put(obj: obj, index: i, value: value)
                }
            }
        default: throw Invalid("Unknown mutation \(action)")
        }
    }

    private func editRichText(_ text: ObjId, _ action: String, _ fields: [Any]) throws {
        if action == "updateSpans" {
            guard fields.count == 2, let spans = fields[0] as? [JSON], let expand = fields[1] as? JSON else {
                throw Invalid("Invalid spans")
            }
            return try updateSpans(
                obj: text,
                spans: spans.map(Span.init(tagged:)),
                defaultExpand: ExpandMark(named: expand["default"]),
                expandByMark: (expand["marks"] as? JSON ?? [:]).mapValues(ExpandMark.init(named:))
            )
        }
        let start = try required(fields.first as? UInt64, "Invalid index")
        switch action {
        case "joinBlock": try joinBlock(obj: text, index: start)
        case "splitBlock":
            let block = try required(fields.last as? JSON).mapValues(AutomergeValue.init(tagged:))
            try splitBlock(obj: text, index: start, block: block)
        default:
            guard fields.count >= 4, let end = fields[1] as? UInt64, let name = fields[2] as? String else {
                throw Invalid("Invalid mark")
            }
            let expand = try ExpandMark(named: fields.last)
            if action == "unmark" {
                try unmark(obj: text, start: start, end: end, expand: expand, name: name)
            } else if case .scalar(let value) = try AutomergeValue(tagged: fields[3]) {
                try mark(obj: text, start: start, end: end, expand: expand, name: name, value: value)
            } else {
                throw Invalid("Expected scalar mark")
            }
        }
    }
}
