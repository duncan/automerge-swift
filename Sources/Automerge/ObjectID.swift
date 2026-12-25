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
/// Compare it with an ``ObjectID`` using `==` or `!=`.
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

extension ObjectID: CustomDebugStringConvertible {
    public var debugDescription: String { AnyObjectID(self).debugDescription }
}

extension AnyObjectID: CustomDebugStringConvertible {
    public var debugDescription: String {
        bytes == MapID.root.bytes ? "root" : bytes.map { hex($0) }.joined()
    }
}
