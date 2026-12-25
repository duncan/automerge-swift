import Automerge
import Foundation

/// Which values encoding may replace with a value of another type.
///
/// In a list, an element whose type can't change is removed instead, and the new one inserted.
public enum TypeChanges: Hashable, Sendable {
    /// None, apart from null.
    case none
    /// A scalar can replace a scalar of another type, such as a string for a number.
    case scalars
    /// Anything can replace anything. Replacing a map, list or text discards it, and other people's edits to it.
    case all
}

/// Encoding met a value of a type that it wasn't allowed to replace.
public struct TypeChangeError: Error, Hashable, Sendable {
    /// Where the value is, from the object that was encoded into.
    public let path: [String]

    public init(path: [String]) { self.path = path }
}

extension DocumentReader where Self: ~Copyable {
    /// Decodes a map, which is the whole document unless you name another.
    public func decode<T: Decodable>(_ type: T.Type = T.self, from map: MapID = .root) throws -> T {
        try AutomergeValue.map(contents(of: map)).decode(type)
    }

    /// Decodes the value for a key. A missing key decodes as null.
    public func decode<T: Decodable>(
        _ type: T.Type = T.self, from key: String, in map: MapID = .root
    ) throws -> T {
        try (self[key, in: map].map { try contents(of: $0) } ?? .null).decode(type)
    }

    /// Decodes an element of a list.
    public func decode<T: Decodable>(_ type: T.Type = T.self, at index: Int, in list: ListID) throws -> T {
        guard let value = try self[index, in: list] else { throw AutomergeError.indexOutOfRange }
        return try contents(of: value).decode(type)
    }
}

extension Transaction {
    /// Makes a map match a value, with as few edits as it can. The map is the whole document unless you name another.
    ///
    /// Keys that the value doesn't have are removed. In lists, elements are matched by their `id` field if they have
    /// one, and otherwise by their whole value. If encoding throws, the transaction stays as it was.
    ///
    /// The value replaces what's there now. If the document could have changed since you decoded the value, use
    /// ``Automerge/Document/encode(_:changedFrom:to:message:at:typeChanges:)`` instead.
    public mutating func encode<T: Encodable>(
        _ value: T, to map: MapID = .root, typeChanges: TypeChanges = .scalars
    ) throws {
        guard case let .map(fields) = try AutomergeValue(encoding: value) else {
            throw EncodingError.invalidValue(value, .init(
                codingPath: [], debugDescription: "Only a value that encodes as a map can be stored as one."
            ))
        }
        try attempt { edit in
            try typeChanges.checked { try edit.match(map, fields, allowing: $0) }
        }
    }

    /// Makes the value for a key match a value, with as few edits as it can.
    public mutating func encode<T: Encodable>(
        _ value: T, to key: String, in map: MapID = .root, typeChanges: TypeChanges = .scalars
    ) throws {
        let value = try AutomergeValue(encoding: value)
        try attempt { edit in
            try typeChanges.checked { try edit.match(.key(key, map), value, allowing: $0) }
        }
    }

    /// Makes an element of a list match a value, with as few edits as it can.
    public mutating func encode<T: Encodable>(
        _ value: T, at index: Int, in list: ListID, typeChanges: TypeChanges = .scalars
    ) throws {
        let value = try AutomergeValue(encoding: value)
        guard try self[index, in: list] != nil else { throw AutomergeError.indexOutOfRange }
        try attempt { edit in
            try typeChanges.checked { try edit.match(.index(index, list), value, allowing: $0) }
        }
    }
}

extension Document {
    /// Encodes a value that you decoded from an earlier version, and keeps what others have changed since.
    ///
    /// ```swift
    /// let heads = document.heads
    /// var trip = try document.snapshot.decode(Trip.self)
    /// // Later, after the person has edited it and other changes have arrived:
    /// try document.encode(trip, changedFrom: heads)
    /// ```
    ///
    /// Your changes are the differences between the value and that version. If the document has moved on, they're made
    /// in a fork of that version, by a new actor, and merged.
    @discardableResult
    public func encode<T: Encodable>(
        _ value: T, changedFrom heads: Heads, to map: MapID = .root,
        message: String? = nil, at date: Date = Date(), typeChanges: TypeChanges = .scalars
    ) throws -> DocumentChange {
        if heads == self.heads {
            return try change(message: message, at: date) {
                try $0.encode(value, to: map, typeChanges: typeChanges)
            }.change
        }
        requireNoTransaction()
        let fork = try snapshot(at: heads).fork()
        try fork.change(message: message, at: date) { try $0.encode(value, to: map, typeChanges: typeChanges) }
        return try merge(fork.snapshot, origin: .local)
    }
}

extension TypeChanges {
    fileprivate func checked(_ body: (Replacements) throws -> Void) throws {
        let allowed: Replacements = switch self {
        case .none: .sameType
        case .scalars: .scalars
        case .all: .anything
        }
        do { try body(allowed) } catch let error as ReplacementError { throw TypeChangeError(path: error.path) }
    }
}
