import struct AutomergeUniffi.ElementId

typealias FfiElementId = AutomergeUniffi.ElementId

/// The identifier of an element in a list or text object.
///
/// An element's identifier is the operation that created its value: the actor that made it and that actor's
/// operation counter. It stays the same wherever the element moves as others insert and delete around it, so you can
/// use it to find the element again, even after merging changes from other collaborators.
///
/// Text written with ``TextEncoding/graphemeCluster`` can store several Unicode scalars in one element.
/// Other writers store one element per scalar, so a Swift `Character` can span several elements. Each block
/// marker is one element. Reopening with a different encoding changes how you count offsets and preserves
/// the stored elements. In a list, setting a new value at an index gives that element a new identifier.
///
/// Read the identifiers of elements with ``DocumentReader/elementIDs(_:in:)``, and find an element's current position
/// with `position(of:in:)`.
///
/// To save an identifier, save its ``description`` and the ``ObjectID/description`` of the object that holds it. Both are
/// safe to store. Read it back with ``init(_:in:)``:
///
/// ```swift
/// let saved = (object: text.description, element: element.description)
/// let restored = TextID(saved.object).flatMap { ElementID(saved.element, in: $0) }
/// ```
///
/// It isn't `Codable`, because its text alone doesn't say which object holds the element.
public struct ElementID: Sendable {
    /// The actor that created the element.
    public let actor: ActorID
    /// The actor's counter for the operation that created the element.
    public let counter: UInt64
    /// The object that holds the element, so that looking it up in another object finds nothing.
    let object: AnyObjectID

    init(ffi: FfiElementId) {
        actor = ActorID(ffi: ffi.actor)
        counter = ffi.counter
        object = AnyObjectID(bytes: ffi.obj)
    }

    func toFfi() -> FfiElementId {
        FfiElementId(obj: object.bytes, actor: [UInt8](actor.data), counter: counter)
    }
}

// An operation's actor and counter identify it within a document, so they alone decide equality.
extension ElementID: Hashable {
    public static func == (lhs: ElementID, rhs: ElementID) -> Bool {
        lhs.actor == rhs.actor && lhs.counter == rhs.counter
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(actor)
        hasher.combine(counter)
    }
}

extension ElementID: CustomStringConvertible {
    /// The identifier in Automerge's form, `counter@actor`, with the actor in lowercase hex.
    public var description: String { OperationID(actor: actor, counter: counter).description }

    /// Creates an identifier from its ``description`` and the list or text that holds the element.
    ///
    /// - Returns: `nil` if the text isn't an element's identifier. If a well-formed one isn't in the object,
    ///   `position(of:in:)` gives `nil`.
    public init?<Kind: SequenceObject>(_ description: String, in object: ObjectID<Kind>) {
        guard let operation = OperationID(description) else { return nil }
        (actor, counter, self.object) = (operation.actor, operation.counter, AnyObjectID(object))
    }
}
