import struct AutomergeUniffi.EncodedOperation
import enum AutomergeUniffi.OperationAction
import struct AutomergeUniffi.OperationId
import enum AutomergeUniffi.OperationPlace

/// One operation inside a ``Change``: a key set, a character inserted, an element deleted, and so on.
///
/// Read them with ``Change/operations()``. An operation names what it edits by ID, because positions depend on the
/// version of the document. For edits with positions, use ``Snapshot/patches(from:)``.
public struct ChangeOperation: Identifiable, Hashable, Sendable {
    /// The key or element that an operation edits.
    public enum Place: Hashable, Sendable {
        /// A key in a map.
        case key(String)
        /// An element of a list or text, named by the operation that inserted it.
        ///
        /// After someone sets a new value at an index, this still names the original insertion, unlike an ``ElementID``.
        case element(OperationID)
        /// A new element of a list or text, just after the one that an operation inserted, or at the start if it's `nil`.
        case insertion(after: OperationID?)
    }

    /// What an operation does.
    public enum Action: Hashable, Sendable {
        /// Writes a value. A new map, list or text starts empty, and later operations fill it.
        case set(Value)
        /// Deletes the values that the ``ChangeOperation/predecessors`` wrote.
        ///
        /// Setting a key in conflict to the value that already shows makes one of these, which deletes the other values.
        case delete
        /// Adds to a counter. A negative amount subtracts.
        case increment(Int64)
        /// Starts a mark on text, or clears it if the value is null.
        ///
        /// The mark ends at the next operation, an ``endMark(expands:)``. `expands` is `true` if text inserted just before
        /// the mark joins it.
        case beginMark(name: String, value: ScalarValue, expands: Bool)
        /// Ends a mark. `expands` is `true` if text inserted just after the mark joins it.
        case endMark(expands: Bool)
    }

    /// The operation's ID. An object that the operation makes has the same ID.
    public let id: OperationID
    /// The map, list or text that the operation edits.
    ///
    /// To read the object, pass this to ``DocumentReader/object(_:)`` in a document that has the change.
    public let object: AnyObjectID
    /// The key or element that the operation edits.
    public let place: Place
    /// What the operation does.
    public let action: Action
    /// The operations whose values this one replaces, deletes or increments.
    ///
    /// It's empty for a new key or element. If there are several, the values were in conflict.
    public let predecessors: [OperationID]

    init(_ ffi: EncodedOperation, actor: ActorID) {
        id = OperationID(actor: actor, counter: ffi.counter)
        object = AnyObjectID(bytes: ffi.obj)
        place = Place(ffi.place)
        action = Action(ffi.action)
        predecessors = ffi.predecessors.map(OperationID.init(ffi:))
    }
}

extension ChangeOperation.Place {
    init(_ ffi: OperationPlace) {
        switch ffi {
        case let .key(key): self = .key(key)
        case let .element(id): self = .element(OperationID(ffi: id))
        case let .insertion(after): self = .insertion(after: after.map(OperationID.init(ffi:)))
        }
    }
}

extension ChangeOperation.Action {
    init(_ ffi: OperationAction) {
        switch ffi {
        case let .set(value): self = .set(Value(ffi: value))
        case .delete: self = .delete
        case let .increment(by): self = .increment(by)
        case let .beginMark(name, value, expand):
            self = .beginMark(name: name, value: .fromFfi(value: value), expands: expand)
        case let .endMark(expand): self = .endMark(expands: expand)
        }
    }
}

extension OperationID {
    init(ffi: OperationId) {
        self.init(actor: ActorID(ffi: ffi.actor), counter: ffi.counter)
    }
}
