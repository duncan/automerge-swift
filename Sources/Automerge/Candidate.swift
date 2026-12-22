import struct AutomergeUniffi.Candidate

typealias FfiCandidate = AutomergeUniffi.Candidate

/// The identifier of an operation: the actor that made it and that actor's operation counter.
///
/// It's the same in every copy of a document.
public struct OperationId: Hashable, Sendable {
    /// The actor that made the operation.
    public let actor: ActorId
    /// The actor's counter for the operation.
    public let counter: UInt64
}

extension OperationId: CustomStringConvertible {
    /// The identifier in Automerge's form, `counter@actor`, with the actor in lowercase hex.
    public var description: String {
        "\(counter)@\(actor.data.map { String(format: "%02hhx", $0) }.joined())"
    }
}

/// One of the values at a key or index, with the operation that wrote it.
///
/// When collaborators set the same key or index at the same time, the document keeps every value until someone
/// sets it again. Read them with ``Document/candidates(obj:key:)`` or ``Document/candidates(obj:index:)``.
public struct Candidate: Identifiable, Hashable, Sendable {
    /// The operation that wrote the value.
    ///
    /// Use its ``OperationId/actor`` to find who wrote the value, with ``Document/author(for:)``.
    public let id: OperationId
    /// The value.
    public let value: Value

    init(ffi: FfiCandidate) {
        id = OperationId(actor: ActorId(ffi: ffi.actor), counter: ffi.counter)
        value = Value.fromFfi(value: ffi.value)
    }
}
