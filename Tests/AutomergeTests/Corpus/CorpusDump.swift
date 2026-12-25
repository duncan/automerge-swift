import Automerge
import Foundation

/// Sorted keys and pretty printing keep the corpus files comparable as text.
indirect enum JSONValue: Equatable, Encodable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var rendered: String {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            return try String(decoding: encoder.encode(self), as: UTF8.self)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .uint(value): try container.encode(value)
        case let .double(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(values): try container.encode(values)
        case let .object(members): try container.encode(members)
        }
    }
}

/// Lowercase hex for a sequence of bytes.
func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
    let digits = Array("0123456789abcdef")
    var output = ""
    for byte in bytes {
        output.append(digits[Int(byte >> 4)])
        output.append(digits[Int(byte & 0x0F)])
    }
    return output
}

/// A typed, lossless dump of a document's current state and change history, used as the expected
/// output for the golden corpus.
///
/// Every value is tagged with its Automerge type (`{"int": -4}`, `{"counter": 5}`,
/// `{"map": {...}}`), so a value that loads with the wrong type shows up as a difference. Floating
/// point values are written with Swift's shortest round-tripping description, so that NaN and the
/// infinities have a form. Where a map key or list element has conflicting values, the dump lists
/// every value along with the one that wins.
enum CorpusDump {
    static func json(for doc: Snapshot) throws -> JSONValue {
        let document = doc.fork()
        return try .object([
            "root": try contents(of: doc),
            "history": .array(doc.changes().map { listed in
                guard let change = document.change(with: listed.hash) else { return .null }
                return .object([
                    "actor": .string(change.actorID.description.lowercased()),
                    "message": change.message.map(JSONValue.string) ?? .null,
                    "time": .int(Int64(change.timestamp?.timeIntervalSince1970 ?? 0)),
                    "deps": .int(Int64(change.deps.count)),
                ])
            }),
        ])
    }

    /// The typed dump of the document's contents alone, without its history. Replicas with the same
    /// changes have the same contents, but may list their history in a different order.
    static func contents(of doc: Snapshot) throws -> JSONValue {
        try value(.map(.root), in: doc)
    }

    /// The untyped JSON that `automerge export` from the Rust CLI produces, for comparing with
    /// output from that tool. Counters and timestamps become plain numbers, text becomes a string,
    /// and bytes become an array of numbers.
    static func exportJSON(for doc: Snapshot) throws -> JSONValue {
        try export(.map(.root), in: doc)
    }

    private static func export(_ value: Value, in doc: Snapshot) throws -> JSONValue {
        switch value {
        case let .map(id):
            var members: [String: JSONValue] = [:]
            for (key, value) in try doc.entries(in: id) {
                members[key] = try export(value, in: doc)
            }
            return .object(members)
        case let .list(id):
            return .array(try doc.values(in: id).map { try export($0, in: doc) })
        case let .text(id):
            return .string(try doc.string(of: id))
        case let .scalar(scalar):
            switch scalar {
            case let .bytes(data): return .array(data.map { .uint(UInt64($0)) })
            case let .string(string): return .string(string)
            case let .uint(uint): return .uint(uint)
            case let .int(int): return .int(int)
            case let .double(double): return .double(double)
            case let .counter(count): return .int(count)
            case let .timestamp(date): return .int(Int64((date.timeIntervalSince1970 * 1000).rounded()))
            case let .bool(bool): return .bool(bool)
            case let .unknown(_, data): return .array(data.map { .uint(UInt64($0)) })
            case .null: return .null
            }
        }
    }

    private static func value(_ value: Value, in doc: Snapshot) throws -> JSONValue {
        switch value {
        case let .map(id):
            var members: [String: JSONValue] = [:]
            for key in try doc.keys(in: id) {
                members[key] = try entry(winner: doc[key, in: id], all: doc.candidates(key, in: id), in: doc)
            }
            return .object(["map": .object(members)])
        case let .list(id):
            var elements: [JSONValue] = []
            for index in try 0 ..< doc.count(of: id) {
                try elements.append(entry(
                    winner: doc[index, in: id], all: doc.candidates(at: index, in: id), in: doc
                ))
            }
            return .object(["list": .array(elements)])
        case let .text(id):
            return .object(["text": .object([
                "value": .string(try doc.string(of: id)),
                "marks": .array(try doc.marks(in: id).map { mark in
                    .object([
                        "start": .uint(UInt64(mark.range.lowerBound)),
                        "end": .uint(UInt64(mark.range.upperBound)),
                        "name": .string(mark.name),
                        "value": scalar(mark.value),
                    ])
                }),
            ])])
        case let .scalar(scalarValue):
            return scalar(scalarValue)
        }
    }

    private static func entry(winner: Value?, all: [Candidate], in doc: Snapshot) throws -> JSONValue {
        guard let winner else { return .null }
        let dumpedWinner = try value(winner, in: doc)
        // Devices that wrote the same value agree, so it's listed once.
        let distinct = Set(all.map(\.value))
        guard distinct.count > 1 else { return dumpedWinner }
        let dumpedAll = try distinct.map { try value($0, in: doc) }
            .sorted { try $0.rendered.utf8.lexicographicallyPrecedes($1.rendered.utf8) }
        return .object(["conflict": .object(["winner": dumpedWinner, "values": .array(dumpedAll)])])
    }

    private static func scalar(_ value: ScalarValue) -> JSONValue {
        switch value {
        case let .bytes(data): return .object(["bytes": .string(hex(data))])
        case let .string(string): return .object(["str": .string(string)])
        case let .uint(uint): return .object(["uint": .uint(uint)])
        case let .int(int): return .object(["int": .int(int)])
        case let .double(double): return .object(["f64": .string(double.description)])
        case let .counter(count): return .object(["counter": .int(count)])
        case let .timestamp(date):
            return .object(["timestamp": .int(Int64((date.timeIntervalSince1970 * 1000).rounded()))])
        case let .bool(bool): return .object(["bool": .bool(bool)])
        case let .unknown(typeCode, data):
            return .object(["unknown": .object(["type": .uint(UInt64(typeCode)), "bytes": .string(hex(data))])])
        case .null: return .object(["null": .null])
        }
    }
}
