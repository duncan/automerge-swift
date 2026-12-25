import Automerge
import Foundation

extension AutomergeValue {
    /// Decodes a value that was read from a document.
    ///
    /// Whole numbers decode as any number type that can hold them.
    public func decode<T: Decodable>(
        _ type: T.Type = T.self, userInfo: [CodingUserInfoKey: Any] = [:]
    ) throws -> T {
        try TreeDecoder(value: self, codingPath: [], userInfo: userInfo).unbox(type)
    }
}

private struct TreeDecoder: Decoder {
    let value: AutomergeValue
    let codingPath: [any CodingKey]
    let userInfo: [CodingUserInfoKey: Any]

    func at(_ value: AutomergeValue, _ key: any CodingKey) -> TreeDecoder {
        TreeDecoder(value: value, codingPath: codingPath + [key], userInfo: userInfo)
    }

    func mismatch(_ type: Any.Type) -> DecodingError {
        if value == .null {
            return .valueNotFound(type, .init(codingPath: codingPath, debugDescription: "Found null instead."))
        }
        return .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "Found \(value) instead."))
    }

    func unbox<T: Decodable>(_ type: T.Type) throws -> T {
        let result: Any
        switch type {
        case is Date.Type:
            guard case let .scalar(.timestamp(date)) = value else { throw mismatch(type) }
            result = date
        case is Data.Type:
            guard case let .scalar(.bytes(data)) = value else { throw mismatch(type) }
            result = data
        case is URL.Type:
            guard case let .scalar(.string(string)) = value else { throw mismatch(type) }
            guard let url = URL(string: string) else {
                throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Not a URL."))
            }
            result = url
        case is AutomergeText.Type:
            guard case let .text(string) = value else { throw mismatch(type) }
            result = AutomergeText(string)
        case is Counter.Type:
            guard case let .scalar(.counter(count)) = value, let count = Int(exactly: count) else {
                throw mismatch(type)
            }
            result = Counter(count)
        default:
            return try T(from: self)
        }
        return result as! T
    }

    func container<Key: CodingKey>(keyedBy _: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case let .map(fields) = value else { throw mismatch([String: Any].self) }
        return KeyedDecodingContainer(KeyedContainer(decoder: self, fields: fields))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case let .list(values) = value else { throw mismatch([Any].self) }
        return ListContainer(decoder: self, values: values)
    }

    func singleValueContainer() -> any SingleValueDecodingContainer { SingleContainer(decoder: self) }
}

private struct KeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: TreeDecoder
    let fields: [String: AutomergeValue]
    var codingPath: [any CodingKey] { decoder.codingPath }
    var allKeys: [Key] { fields.keys.compactMap(Key.init(stringValue:)) }

    private func child(_ key: any CodingKey) throws -> TreeDecoder {
        guard let value = fields[key.stringValue] else {
            throw DecodingError.keyNotFound(
                key, .init(codingPath: codingPath, debugDescription: "No value for \(key.stringValue).")
            )
        }
        return decoder.at(value, key)
    }

    func contains(_ key: Key) -> Bool { fields[key.stringValue] != nil }
    func decodeNil(forKey key: Key) throws -> Bool { try child(key).value == .null }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try child(key).unbox(type) }
    func nestedContainer<Nested: CodingKey>(
        keyedBy type: Nested.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<Nested> { try child(key).container(keyedBy: type) }
    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try child(key).unkeyedContainer()
    }
    func superDecoder() throws -> any Decoder { try child(AnyKey("super")) }
    func superDecoder(forKey key: Key) throws -> any Decoder { try child(key) }
}

private struct ListContainer: UnkeyedDecodingContainer {
    let decoder: TreeDecoder
    let values: [AutomergeValue]
    var currentIndex = 0

    var codingPath: [any CodingKey] { decoder.codingPath }
    var count: Int? { values.count }
    var isAtEnd: Bool { currentIndex >= values.count }

    /// Moves to the next element only if reading this one works, as `Codable` requires.
    private mutating func next<T>(_ type: Any.Type, _ read: (TreeDecoder) throws -> T) throws -> T {
        let key = AnyKey(currentIndex)
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                type, .init(codingPath: codingPath + [key], debugDescription: "The list has no more elements.")
            )
        }
        let result = try read(decoder.at(values[currentIndex], key))
        currentIndex += 1
        return result
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, values[currentIndex] == .null else { return false }
        currentIndex += 1
        return true
    }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next(type) { try $0.unbox(type) } }
    mutating func nestedContainer<Nested: CodingKey>(
        keyedBy type: Nested.Type
    ) throws -> KeyedDecodingContainer<Nested> { try next([String: Any].self) { try $0.container(keyedBy: type) } }
    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next([Any].self) { try $0.unkeyedContainer() }
    }
    mutating func superDecoder() throws -> any Decoder { try next((any Decoder).self) { $0 } }
}

private struct SingleContainer: SingleValueDecodingContainer {
    let decoder: TreeDecoder
    var codingPath: [any CodingKey] { decoder.codingPath }

    private func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let result: T? = switch decoder.value {
        case let .scalar(.int(value)): T(exactly: value)
        case let .scalar(.uint(value)): T(exactly: value)
        default: throw decoder.mismatch(type)
        }
        guard let result else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: codingPath, debugDescription: "\(decoder.value) doesn't fit in \(type).")
            )
        }
        return result
    }

    func decodeNil() -> Bool { decoder.value == .null }
    func decode(_ type: Bool.Type) throws -> Bool {
        guard case let .scalar(.bool(value)) = decoder.value else { throw decoder.mismatch(type) }
        return value
    }
    func decode(_ type: String.Type) throws -> String {
        guard case let .scalar(.string(value)) = decoder.value else { throw decoder.mismatch(type) }
        return value
    }
    func decode(_ type: Double.Type) throws -> Double {
        switch decoder.value {
        case let .scalar(.double(value)): value
        case let .scalar(.int(value)): Double(value)
        case let .scalar(.uint(value)): Double(value)
        default: throw decoder.mismatch(type)
        }
    }
    func decode(_: Float.Type) throws -> Float { try Float(decode(Double.self)) }
    func decode(_ type: Int.Type) throws -> Int { try integer(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try integer(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try integer(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try integer(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try integer(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try integer(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try integer(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try integer(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try integer(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try integer(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decoder.unbox(type) }
}
