import struct AutomergeUniffi.HydratedField
import enum AutomergeUniffi.HydratedValue
import enum AutomergeUniffi.Value
import Foundation

/// One value in a document: a scalar, or the ID of an object.
///
/// Reading a key or an element gives you this. To read an object with everything in it, use
/// ``DocumentReader/contents(of:)-(MapID)``.
public enum Value: Hashable, Sendable {
    case map(MapID)
    case list(ListID)
    case text(TextID)
    case scalar(ScalarValue)

    init(ffi: AutomergeUniffi.Value) {
        switch ffi {
        case let .object(.map, id): self = .map(MapID(bytes: id))
        case let .object(.list, id): self = .list(ListID(bytes: id))
        case let .object(.text, id): self = .text(TextID(bytes: id))
        case let .scalar(value): self = .scalar(ScalarValue.fromFfi(value: value))
        }
    }
}

/// What a value holds, or `nil` if it's of another type.
///
/// A missing key is `nil` too. To tell the two apart, match the value's case.
extension Value {
    public var mapID: MapID? { if case let .map(id) = self { id } else { nil } }
    public var listID: ListID? { if case let .list(id) = self { id } else { nil } }
    public var textID: TextID? { if case let .text(id) = self { id } else { nil } }
    public var scalarValue: ScalarValue? { if case let .scalar(value) = self { value } else { nil } }
    public var stringValue: String? { scalarValue?.stringValue }
    /// An integer. An unsigned integer or a counter is another type.
    public var intValue: Int64? { scalarValue?.intValue }
    public var uintValue: UInt64? { scalarValue?.uintValue }
    public var doubleValue: Double? { scalarValue?.doubleValue }
    public var boolValue: Bool? { scalarValue?.boolValue }
    public var dateValue: Date? { scalarValue?.dateValue }
    public var dataValue: Data? { scalarValue?.dataValue }
    public var counterValue: Int64? { scalarValue?.counterValue }
    public var isNull: Bool { scalarValue?.isNull ?? false }
}

/// A value with everything in it: a scalar, text, or a map or list of more values.
///
/// The same type reads, creates and updates nested content.
public indirect enum AutomergeValue: Hashable, Sendable {
    case map([String: AutomergeValue])
    case list([AutomergeValue])
    /// Text that people can edit together, without marks or block markers. For a string that's always replaced whole, use a scalar.
    case text(String)
    case scalar(ScalarValue)

    init(ffi: HydratedValue) throws(AutomergeError) {
        switch ffi {
        case let .scalar(value): self = .scalar(ScalarValue.fromFfi(value: value))
        case let .map(value): self = try .map(fields(ffi: value))
        case let .list(value): self = try .list(value.map { value throws(AutomergeError) in try AutomergeValue(ffi: value) })
        case let .text(value): self = .text(value)
        }
    }

    func toFfi() throws(AutomergeError) -> HydratedValue {
        switch self {
        case let .scalar(value): return try .scalar(value: value.toFfi())
        case let .map(value): return try .map(value: ffiFields(value))
        case let .list(value): return try .list(value: engine { try value.map { try $0.toFfi() } })
        case let .text(value): return .text(value: value)
        }
    }
}

func ffiFields(_ fields: [String: AutomergeValue]) throws(AutomergeError) -> [HydratedField] {
    try engine { try fields.map { try HydratedField(key: $0.key, value: $0.value.toFfi()) } }
}

/// Swift strings are equal if they're canonically equivalent, such as "é" as one or two scalars, but Automerge compares
/// keys byte by byte. Keeping one of two such keys at random would lose the other's value.
func fields(ffi: [HydratedField]) throws(AutomergeError) -> [String: AutomergeValue] {
    var fields = [String: AutomergeValue](minimumCapacity: ffi.count)
    for field in ffi {
        guard try fields.updateValue(AutomergeValue(ffi: field.value), forKey: field.key) == nil else {
            throw .equivalentKeys(field.key)
        }
    }
    return fields
}

extension AutomergeValue {
    public static func string(_ value: String) -> Self { .scalar(.string(value)) }
    public static func int(_ value: Int64) -> Self { .scalar(.int(value)) }
    public static func uint(_ value: UInt64) -> Self { .scalar(.uint(value)) }
    public static func double(_ value: Double) -> Self { .scalar(.double(value)) }
    public static func bool(_ value: Bool) -> Self { .scalar(.bool(value)) }
    public static func bytes(_ value: Data) -> Self { .scalar(.bytes(value)) }
    public static func counter(_ value: Int64) -> Self { .scalar(.counter(value)) }
    public static func timestamp(_ value: Date) -> Self { .scalar(.timestamp(value)) }
    public static var null: Self { .scalar(.null) }
}

/// What a value holds, or `nil` if it's of another type.
extension AutomergeValue {
    public var mapValue: [String: AutomergeValue]? { if case let .map(fields) = self { fields } else { nil } }
    public var listValue: [AutomergeValue]? { if case let .list(values) = self { values } else { nil } }
    public var textValue: String? { if case let .text(value) = self { value } else { nil } }
    public var scalarValue: ScalarValue? { if case let .scalar(value) = self { value } else { nil } }
    public var stringValue: String? { scalarValue?.stringValue }
    /// An integer. An unsigned integer or a counter is another type.
    public var intValue: Int64? { scalarValue?.intValue }
    public var uintValue: UInt64? { scalarValue?.uintValue }
    public var doubleValue: Double? { scalarValue?.doubleValue }
    public var boolValue: Bool? { scalarValue?.boolValue }
    public var dateValue: Date? { scalarValue?.dateValue }
    public var dataValue: Data? { scalarValue?.dataValue }
    public var counterValue: Int64? { scalarValue?.counterValue }
    public var isNull: Bool { scalarValue?.isNull ?? false }
}

extension AutomergeValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    /// Creates a scalar string. For text that people can edit together, use ``text(_:)``.
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: AutomergeValue...) { self = .list(elements) }
    public init(dictionaryLiteral elements: (String, AutomergeValue)...) {
        self = .map(Dictionary(elements) { $1 })
    }
}

extension AutomergeValue: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .map(fields):
            "{" + fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "}"
        case let .list(values): "[" + values.map(\.description).joined(separator: ", ") + "]"
        case let .text(string): "Text(\(string))"
        case let .scalar(value): value.description
        }
    }
}
