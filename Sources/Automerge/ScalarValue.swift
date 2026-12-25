import enum AutomergeUniffi.ScalarValue
import Foundation

typealias FFIScalar = AutomergeUniffi.ScalarValue

/// A type that represents a primitive Automerge value.
public enum ScalarValue: Equatable, Hashable, Sendable {
    /// A byte buffer.
    case bytes(Data)
    /// A string.
    case string(String)
    /// An unsigned integer.
    case uint(UInt64)
    /// A signed integer.
    case int(Int64)
    /// A floating point number.
    case double(Double)
    /// An integer counter.
    case counter(Int64)
    /// A 64-bit signed integer that represents the number of milliseconds since the UNIX epoch.
    ///
    /// Writing a date that isn't finite, or that doesn't fit in 64-bit milliseconds, throws an error.
    case timestamp(Date)
    /// A Boolean value.
    case bool(Bool)
    /// An unknown, raw scalar type.
    ///
    /// This type is reserved for forward compatibility, and is not expected to be created directly.
    case unknown(typeCode: UInt8, data: Data)
    /// A null.
    case null

    func toFfi() throws(AutomergeError) -> FFIScalar {
        switch self {
        case let .bytes(b):
            return .bytes(value: Array(b))
        case let .string(s):
            return .string(value: s)
        case let .uint(i):
            return .uint(value: i)
        case let .int(i):
            return .int(value: i)
        case let .double(d):
            return .f64(value: d)
        case let .counter(i):
            return .counter(value: i)
        case let .timestamp(date):
            // Date counts from 2001, so a whole millisecond can come back as slightly less. Round to the nearest one.
            let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
            guard let value = Int64(exactly: milliseconds) else {
                throw AutomergeError.dateOutOfRange
            }
            return .timestamp(value: value)
        case let .bool(v):
            return .boolean(value: v)
        case let .unknown(t, d):
            return .unknown(typeCode: t, data: Array(d))
        case .null:
            return .null
        }
    }

    static func fromFfi(value: FFIScalar) -> Self {
        switch value {
        case let .bytes(value):
            return .bytes(Data(value))
        case let .string(value):
            return .string(value)
        case let .uint(value):
            return .uint(value)
        case let .int(value):
            return .int(value)
        case let .f64(value):
            return .double(value)
        case let .counter(value):
            return .counter(value)
        case let .timestamp(value):
            return .timestamp(Date(timeIntervalSince1970: Double(value) / 1000))
        case let .boolean(value):
            return .bool(value)
        case let .unknown(typeCode, data):
            return .unknown(typeCode: typeCode, data: Data(data))
        case .null:
            return .null
        }
    }
}

extension ScalarValue {
    /// Returns a Boolean value that indicates whether two scalar values are equal.
    ///
    /// Floating point values compare as `Double` does, except that NaN equals NaN, so that every value
    /// equals itself, as `Equatable` and `Hashable` require. Without that, a document holding NaN wouldn't
    /// equal a copy of itself, and sets of values couldn't find a NaN they contain.
    public static func == (lhs: ScalarValue, rhs: ScalarValue) -> Bool {
        switch (lhs, rhs) {
        case let (.bytes(lhs), .bytes(rhs)): return lhs == rhs
        case let (.string(lhs), .string(rhs)): return lhs == rhs
        case let (.uint(lhs), .uint(rhs)): return lhs == rhs
        case let (.int(lhs), .int(rhs)): return lhs == rhs
        case let (.double(lhs), .double(rhs)): return lhs == rhs || (lhs.isNaN && rhs.isNaN)
        case let (.counter(lhs), .counter(rhs)): return lhs == rhs
        case let (.timestamp(lhs), .timestamp(rhs)): return lhs == rhs
        case let (.bool(lhs), .bool(rhs)): return lhs == rhs
        case let (.unknown(lhsType, lhsData), .unknown(rhsType, rhsData)):
            return lhsType == rhsType && lhsData == rhsData
        case (.null, .null): return true
        default: return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .bytes(data): hasher.combine(0); hasher.combine(data)
        case let .string(string): hasher.combine(1); hasher.combine(string)
        case let .uint(uint): hasher.combine(2); hasher.combine(uint)
        case let .int(int): hasher.combine(3); hasher.combine(int)
        // Every NaN hashes the same, since they're all equal.
        case let .double(double): hasher.combine(4); hasher.combine(double.isNaN ? .nan : double)
        case let .counter(count): hasher.combine(5); hasher.combine(count)
        case let .timestamp(date): hasher.combine(6); hasher.combine(date)
        case let .bool(bool): hasher.combine(7); hasher.combine(bool)
        case let .unknown(typeCode, data): hasher.combine(8); hasher.combine(typeCode); hasher.combine(data)
        case .null: hasher.combine(9)
        }
    }
}

extension ScalarValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

/// What a value holds, or `nil` if it's of another type.
extension ScalarValue {
    public var stringValue: String? { if case let .string(value) = self { value } else { nil } }
    /// An integer from ``int(_:)``. An unsigned integer or a counter is another type.
    public var intValue: Int64? { if case let .int(value) = self { value } else { nil } }
    public var uintValue: UInt64? { if case let .uint(value) = self { value } else { nil } }
    public var doubleValue: Double? { if case let .double(value) = self { value } else { nil } }
    public var boolValue: Bool? { if case let .bool(value) = self { value } else { nil } }
    public var dateValue: Date? { if case let .timestamp(value) = self { value } else { nil } }
    public var dataValue: Data? { if case let .bytes(value) = self { value } else { nil } }
    public var counterValue: Int64? { if case let .counter(value) = self { value } else { nil } }
    public var isNull: Bool { self == .null }
}

extension ScalarValue: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .bool(boolValue):
            return "Boolean(\(boolValue))"
        case let .bytes(data):
            let start = data.prefix(16).map { Swift.String(format: "%02hhx", $0) }.joined()
            return "Data(\(start)\(data.count > 16 ? "…" : ""))"
        case let .string(stringVal):
            return "String(\(stringVal))"
        case let .uint(uintVal):
            return "UInt(\(uintVal))"
        case let .int(intValue):
            return "Int(\(intValue))"
        case let .double(doubleValue):
            return "Double(\(doubleValue))"
        case let .counter(intValue):
            return "Counter(\(intValue))"
        case let .timestamp(intValue):
            return "Timestamp(\(intValue))"
        case let .unknown(typeCode: typeCode, data: data):
            return "Unknown(type: \(typeCode), data: \(data.map { Swift.String(format: "%02hhx", $0) }.joined()))"
        case .null:
            return "Null()"
        }
    }
}
