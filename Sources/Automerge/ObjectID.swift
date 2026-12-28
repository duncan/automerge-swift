import AutomergeUniffi

/// The kind of a map object, for ``ObjectID``.
public enum MapObject {}
/// The kind of a list object, for ``ObjectID``.
public enum ListObject: SequenceObject {}
/// The kind of a text object, for ``ObjectID``.
public enum TextObject: SequenceObject {}

/// A kind of object whose elements have positions: a list or text.
public protocol SequenceObject {}

/// Identifies a map, list or text in a document.
///
/// The kind is part of the type, so a text operation on a map doesn't compile. IDs stay the same in every copy of a
/// document. Don't keep the ID of an object made in a transaction that rolls back: a later object can get the same one.
///
/// To save an ID or send it to someone else, use its ``description``, or encode it with `Codable`. Both give the same
/// text, which is safe to store. Automerge's JavaScript library uses the same form:
///
/// ```swift
/// let saved = notes.description         // such as "1@aa"
/// let restored = TextID(saved)
/// ```
///
/// The text doesn't say which document the object is in, or what kind it is. Save the document's identity too. If you
/// don't know the kind, read the text as an ``AnyObjectID`` and look it up with ``DocumentReader/object(_:)``. Editing an
/// object as the wrong kind throws ``AutomergeError/wrongObjectType``.
public struct ObjectID<Kind>: Hashable, Sendable {
    let bytes: [UInt8]
}

public typealias MapID = ObjectID<MapObject>
public typealias ListID = ObjectID<ListObject>
public typealias TextID = ObjectID<TextObject>

extension MapID {
    /// The map at the top of every document.
    public static let root = MapID(bytes: AutomergeUniffi.root())
}

/// Identifies an object without saying what kind it is, as in a ``Patch``.
///
/// Compare it with an ``ObjectID`` using `==` or `!=`. To read or edit the object, get its ``MapID``, ``ListID`` or
/// ``TextID`` with ``DocumentReader/object(_:)``. Save it in the same form as an ``ObjectID``.
public struct AnyObjectID: Hashable, Sendable {
    let bytes: [UInt8]

    public init<Kind>(_ id: ObjectID<Kind>) {
        bytes = id.bytes
    }

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    public static func == <Kind>(any: AnyObjectID, id: ObjectID<Kind>) -> Bool {
        any.bytes == id.bytes
    }

    public static func == <Kind>(id: ObjectID<Kind>, any: AnyObjectID) -> Bool { any == id }
    public static func != <Kind>(any: AnyObjectID, id: ObjectID<Kind>) -> Bool { !(any == id) }
    public static func != <Kind>(id: ObjectID<Kind>, any: AnyObjectID) -> Bool { !(any == id) }
}

extension AnyObjectID: LosslessStringConvertible {
    /// The ID in Automerge's form: `_root`, or `counter@actor` for the operation that made the object, with the actor in
    /// lowercase hex.
    public var description: String { objectIdToString(id: bytes) }

    /// Creates an ID from its ``description``, or from an object ID written by Automerge's JavaScript library.
    ///
    /// - Returns: `nil` if the text isn't an object ID. A well-formed ID can still belong to an object that a document
    ///   doesn't have.
    public init?(_ description: String) {
        if description == "_root" {
            self.init(MapID.root)
            return
        }
        guard let operation = OperationID(description),
            let bytes = objectIdFromOperation(actor: [UInt8](operation.actor.data), counter: operation.counter)
        else { return nil }
        self.init(bytes: bytes)
    }
}

extension ObjectID: LosslessStringConvertible {
    /// The ID in Automerge's form: `_root`, or `counter@actor` for the operation that made the object, with the actor in
    /// lowercase hex.
    public var description: String { AnyObjectID(self).description }

    /// Creates an ID from its ``description``, or from an object ID written by Automerge's JavaScript library.
    ///
    /// The text doesn't say what kind of object it is, so make sure that you use the kind you saved.
    ///
    /// - Returns: `nil` if the text isn't an object ID, or is the root and this isn't a ``MapID``. A well-formed ID can
    ///   still belong to an object that a document doesn't have, or that is another kind.
    public init?(_ description: String) {
        guard let id = AnyObjectID(description), id != MapID.root || Kind.self == MapObject.self else { return nil }
        self.init(bytes: id.bytes)
    }
}

extension AnyObjectID: CustomDebugStringConvertible {
    /// The same as ``description``.
    public var debugDescription: String { description }
}

extension ObjectID: CustomDebugStringConvertible {
    /// The same as ``description``.
    public var debugDescription: String { description }
}

extension AnyObjectID: Codable {
    /// Decodes an ID from its ``description``.
    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, "an object ID")
    }

    /// Encodes the ID as its ``description``.
    public func encode(to encoder: any Encoder) throws {
        try encodeText(self, to: encoder)
    }
}

extension ObjectID: Codable {
    /// Decodes an ID from its ``description``.
    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, "the ID of this kind of object")
    }

    /// Encodes the ID as its ``description``.
    public func encode(to encoder: any Encoder) throws {
        try encodeText(self, to: encoder)
    }
}

func decodeText<ID: LosslessStringConvertible>(from decoder: any Decoder, _ expected: String) throws -> ID {
    let container = try decoder.singleValueContainer()
    guard let id = try ID(container.decode(String.self)) else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "The text isn't \(expected)")
    }
    return id
}

func encodeText(_ id: some LosslessStringConvertible, to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(id.description)
}
