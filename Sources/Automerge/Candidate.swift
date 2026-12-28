import struct AutomergeUniffi.Candidate

typealias FfiCandidate = AutomergeUniffi.Candidate

/// The identifier of an operation: the actor that made it and that actor's operation counter.
///
/// It's the same in every copy of a document. To save one, use its ``description``, or encode it with `Codable`. The
/// text is safe to store.
public struct OperationID: Hashable, Sendable {
    /// The actor that made the operation.
    public let actor: ActorID
    /// The actor's counter for the operation.
    public let counter: UInt64
}

extension OperationID: LosslessStringConvertible {
    /// The identifier in Automerge's form, `counter@actor`, with the actor in lowercase hex.
    public var description: String { "\(counter)@\(actor)" }

    /// Creates an identifier from its ``description``.
    ///
    /// - Returns: `nil` if the text isn't an operation's identifier. A well-formed one can still belong to an operation
    ///   that a document doesn't have.
    public init?(_ description: String) {
        let parts = description.utf8.split(separator: UInt8(ascii: "@"), omittingEmptySubsequences: false)
        // Counters start at 1, and the core stores them in 32 bits.
        guard parts.count == 2, let counter = UInt32(Substring(parts[0])), counter > 0,
            let actor = bytes(hex: parts[1])
        else { return nil }
        self.init(actor: ActorID(ffi: actor), counter: UInt64(counter))
        // Other spellings of the same number or actor would make two texts for one identifier.
        guard self.description.utf8.elementsEqual(description.utf8) else { return nil }
    }
}

extension OperationID: Codable {
    /// Decodes an identifier from its ``description``.
    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, "an operation ID")
    }

    /// Encodes the identifier as its ``description``.
    public func encode(to encoder: any Encoder) throws {
        try encodeText(self, to: encoder)
    }
}

/// One of the values at a key or index, with the operation that wrote it.
///
/// When collaborators set the same key or index at the same time, the document keeps every value until someone
/// sets it again. Read them with ``DocumentReader/candidates(_:in:)`` or ``DocumentReader/candidates(at:in:)``.
public struct Candidate: Identifiable, Hashable, Sendable {
    /// The operation that wrote the value.
    ///
    /// Use its ``OperationID/actor`` to find who wrote the value, with ``Document/author(of:)``.
    public let id: OperationID
    /// The value.
    public let value: Value

    init(ffi: FfiCandidate) {
        id = OperationID(actor: ActorID(ffi: ffi.actor), counter: ffi.counter)
        value = Value(ffi: ffi.value)
    }
}
