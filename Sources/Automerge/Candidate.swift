import struct AutomergeUniffi.Candidate

typealias FfiCandidate = AutomergeUniffi.Candidate

/// The identifier of an operation: the actor that made it and that actor's operation counter.
///
/// It's the same in every copy of a document.
public struct OperationID: Hashable, Sendable {
    /// The actor that made the operation.
    public let actor: ActorID
    /// The actor's counter for the operation.
    public let counter: UInt64
}

extension OperationID: CustomStringConvertible {
    /// The identifier in Automerge's form, `counter@actor`, with the actor in lowercase hex.
    public var description: String {
        "\(counter)@\(actor.data.map { hex($0) }.joined())"
    }
}

/// One of the values at a key or index, with the operation that wrote it.
///
/// When collaborators set the same key or index at the same time, the document keeps every value until someone
/// sets it again. Read them with ``DocumentReader/candidates(_:in:)`` or ``DocumentReader/candidates(at:in:)``.
public struct Candidate: Identifiable, Hashable, Sendable {
    /// The operation that wrote the value.
    ///
    /// Use its ``OperationID/actor`` to find who wrote the value, with ``Snapshot/author(of:)``.
    public let id: OperationID
    /// The value.
    public let value: Value

    init(ffi: FfiCandidate) {
        id = OperationID(actor: ActorID(ffi: ffi.actor), counter: ffi.counter)
        value = Value(ffi: ffi.value)
    }
}
