import Automerge
import Foundation

extension AutomergeValue {
    /// Encodes a value as it would be stored in a document.
    ///
    /// `Date`, `Data`, ``AutomergeText`` and ``Counter`` become Automerge's own types, and a `URL` becomes a string.
    public init<T: Encodable>(encoding value: T, userInfo: [CodingUserInfoKey: Any] = [:]) throws {
        let node = Node()
        try TreeEncoder(node: node, codingPath: [], userInfo: userInfo).box(value)
        self = node.result
    }
}

/// A place in the value being built. Containers share it, because `Codable` can keep one and fill it in later.
private final class Node {
    enum Content {
        case empty
        case value(AutomergeValue)
        case map([String: Node])
        case list([Node])
    }

    var content = Content.empty

    var result: AutomergeValue {
        switch content {
        case .empty: .map([:])
        case let .value(value): value
        case let .map(fields): .map(fields.mapValues(\.result))
        case let .list(nodes): .list(nodes.map(\.result))
        }
    }

    func child(_ key: String) -> Node {
        var fields: [String: Node] = [:]
        if case let .map(existing) = content { fields = existing }
        content = .empty // Otherwise changing the fields copies them.
        let node = Node()
        fields[key] = node
        content = .map(fields)
        return node
    }

    func append() -> Node {
        var nodes: [Node] = []
        if case let .list(existing) = content { nodes = existing }
        content = .empty // Otherwise appending copies the list, which takes quadratic time.
        let node = Node()
        nodes.append(node)
        content = .list(nodes)
        return node
    }

    var count: Int {
        if case let .list(nodes) = content { nodes.count } else { 0 }
    }
}

extension Date {
    /// The date as a document returns it, in whole milliseconds, so that a date that hasn't changed compares as equal.
    fileprivate var asStored: Date { Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000) }
}

private struct TreeEncoder: Encoder {
    let node: Node
    let codingPath: [any CodingKey]
    let userInfo: [CodingUserInfoKey: Any]

    func box<T: Encodable>(_ value: T) throws {
        switch value {
        case let value as Date: node.content = .value(.timestamp(value.asStored))
        case let value as Data: node.content = .value(.bytes(value))
        case let value as URL: node.content = .value(.string(value.absoluteString))
        case let value as AutomergeText: node.content = .value(.text(value.value))
        case let value as Counter: node.content = .value(.counter(Int64(value.value)))
        default: try value.encode(to: self)
        }
    }

    func at(_ node: Node, _ key: any CodingKey) -> TreeEncoder {
        TreeEncoder(node: node, codingPath: codingPath + [key], userInfo: userInfo)
    }

    func container<Key: CodingKey>(keyedBy _: Key.Type) -> KeyedEncodingContainer<Key> {
        if case .map = node.content {} else { node.content = .map([:]) }
        return KeyedEncodingContainer(KeyedContainer(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        if case .list = node.content {} else { node.content = .list([]) }
        return ListContainer(encoder: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { SingleContainer(encoder: self) }
}

private struct KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: TreeEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }

    private func child(_ key: any CodingKey) -> TreeEncoder {
        encoder.at(encoder.node.child(key.stringValue), key)
    }

    func encodeNil(forKey key: Key) { child(key).node.content = .value(.null) }
    func encode<T: Encodable>(_ value: T, forKey key: Key) throws { try child(key).box(value) }
    func nestedContainer<Nested: CodingKey>(
        keyedBy type: Nested.Type, forKey key: Key
    ) -> KeyedEncodingContainer<Nested> { child(key).container(keyedBy: type) }
    func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { child(key).unkeyedContainer() }
    func superEncoder() -> any Encoder { child(AnyKey("super")) }
    func superEncoder(forKey key: Key) -> any Encoder { child(key) }
}

private struct ListContainer: UnkeyedEncodingContainer {
    let encoder: TreeEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }
    var count: Int { encoder.node.count }

    private func child() -> TreeEncoder {
        let key = AnyKey(count)
        return encoder.at(encoder.node.append(), key)
    }

    func encodeNil() { child().node.content = .value(.null) }
    func encode<T: Encodable>(_ value: T) throws { try child().box(value) }
    func nestedContainer<Nested: CodingKey>(keyedBy type: Nested.Type) -> KeyedEncodingContainer<Nested> {
        child().container(keyedBy: type)
    }
    func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { child().unkeyedContainer() }
    func superEncoder() -> any Encoder { child() }
}

private struct SingleContainer: SingleValueEncodingContainer {
    let encoder: TreeEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }

    private func store(_ value: AutomergeValue) { encoder.node.content = .value(value) }

    func encodeNil() { store(.null) }
    func encode(_ value: Bool) { store(.bool(value)) }
    func encode(_ value: String) { store(.string(value)) }
    func encode(_ value: Double) { store(.double(value)) }
    func encode(_ value: Float) { store(.double(Double(value))) }
    func encode(_ value: Int) { store(.int(Int64(value))) }
    func encode(_ value: Int8) { store(.int(Int64(value))) }
    func encode(_ value: Int16) { store(.int(Int64(value))) }
    func encode(_ value: Int32) { store(.int(Int64(value))) }
    func encode(_ value: Int64) { store(.int(value)) }
    func encode(_ value: UInt) { store(.uint(UInt64(value))) }
    func encode(_ value: UInt8) { store(.uint(UInt64(value))) }
    func encode(_ value: UInt16) { store(.uint(UInt64(value))) }
    func encode(_ value: UInt32) { store(.uint(UInt64(value))) }
    func encode(_ value: UInt64) { store(.uint(value)) }
    func encode<T: Encodable>(_ value: T) throws { try encoder.box(value) }
}

struct AnyKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) { (stringValue, intValue) = (string, nil) }
    init(_ index: Int) { (stringValue, intValue) = (String(index), index) }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { self.init(intValue) }
}
