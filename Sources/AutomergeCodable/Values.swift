/// Text that people edit together, in a `Codable` type.
///
/// Encoding one compares it with the text in the document and makes only the edits that differ, so it merges with
/// other people's edits. A `String` property is replaced whole instead.
public struct AutomergeText: Hashable, Sendable {
    public var value: String

    public init(_ value: String = "") { self.value = value }
}

extension AutomergeText: Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral value: String) { self.init(value) }
    public var description: String { value }

    /// Any other encoder or decoder treats it as a string.
    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// A number that people add to at the same time, in a `Codable` type.
///
/// Encoding one adds the difference from the document's count, so when copies merge, everyone's additions are kept.
/// An `Int` property is replaced whole instead.
public struct Counter: Hashable, Sendable {
    public var value: Int

    public init(_ value: Int = 0) { self.value = value }

    public static func += (counter: inout Counter, amount: Int) { counter.value += amount }
    public static func -= (counter: inout Counter, amount: Int) { counter.value -= amount }
}

extension Counter: Codable, ExpressibleByIntegerLiteral, CustomStringConvertible {
    public init(integerLiteral value: Int) { self.init(value) }
    public var description: String { String(value) }

    /// Any other encoder or decoder treats it as an integer.
    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(Int.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
