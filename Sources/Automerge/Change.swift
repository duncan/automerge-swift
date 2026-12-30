import AutomergeUniffi
import Foundation

typealias FfiChange = AutomergeUniffi.Change

/// A type that encapsulates a change, and any associated metadata, to an Automerge document.
public struct Change: Hashable, Sendable {
    /// The identity of the actor that made the change.
    public let actorID: ActorID
    /// The author stored in this change itself, which is `nil` for most changes.
    ///
    /// Automerge stores an author only in the first change each actor makes, and it covers all that actor's
    /// changes. To find the author of any change, use ``Document/author(of:)``.
    public let recordedAuthor: AuthorID?
    /// The position of the change among those its actor made, starting at 1.
    public let sequenceNumber: UInt64
    /// The counter of the first operation in the change.
    ///
    /// The operations in a change have consecutive counters, from `startOp` through ``maxOp``.
    public let startOp: UInt64
    /// The counter of the last operation in the change. If the change is empty, it's one less than ``startOp``.
    public let maxOp: UInt64
    /// How many operations the change has. ``operations()`` reads them.
    public var operationCount: Int { Int(maxOp + 1 - startOp) }
    /// An optional message associated with the change.
    public let message: String?
    /// The list of changes that this change depends upon.
    public let deps: [ChangeHash]
    /// When the change was made, in whole seconds, or `nil` if it doesn't say.
    public let timestamp: Date?
    /// The encoded bytes of the change operation.
    public let bytes: Data
    /// The identity of the change, its hash.
    public let hash: ChangeHash

    /// Creates a change by decoding the bytes of an encoded change.
    ///
    /// Use this to inspect a change you've received before applying it, for example to check who made it.
    /// The bytes are those of a single change, as ``bytes`` provides.
    ///
    /// - Parameter bytes: The encoded bytes of one change.
    /// - Throws: ``AutomergeError/invalidChanges(_:)`` if the bytes aren't a valid change.
    public init(bytes: Data) throws(AutomergeError) {
        self.init(try engine {
            try AutomergeUniffi.decodeChange(bytes: Array(bytes))
        })
    }

    /// Reads the changes in encoded data without applying them.
    ///
    /// Use this to check a batch you've received from ``Snapshot/encodedChanges(since:)`` before you pass it to
    /// ``Document/apply(_:)``:
    ///
    /// ```swift
    /// let changes = try Change.changes(in: data)
    /// if changes.allSatisfy({ $0.operationCount < 10_000 }) {
    ///     try document.apply(data)
    /// }
    /// ```
    ///
    /// The data can also hold saved documents, which give all their changes. The changes are in the order of the data. They
    /// can include some that a document already has, and can need others that aren't in the data.
    ///
    /// - Throws: ``AutomergeError/invalidChanges(_:)`` if any of the data is damaged or cut short, as `apply` does.
    public static func changes(in encodedChanges: Data) throws(AutomergeError) -> [Change] {
        try engine { try AutomergeUniffi.decodeChanges(data: [UInt8](encodedChanges)) }.map(Change.init)
    }

    /// Reads what the change did, one operation at a time, in order.
    ///
    /// This decodes the operations each time you call it. A change can have many: typing a word makes one for each
    /// character. To see the effect of a change on a document instead, use ``Snapshot/patches(from:)``.
    ///
    /// - Throws: ``AutomergeError/invalidChanges(_:)`` if an operation doesn't make sense. ``init(bytes:)`` and
    ///   ``changes(in:)`` don't check for that.
    public func operations() throws(AutomergeError) -> [ChangeOperation] {
        try engine { try AutomergeUniffi.decodeOperations(bytes: [UInt8](bytes)) }
            .map { ChangeOperation($0, actor: actorID) }
    }

    init(_ ffi: FfiChange) {
        actorID = ActorID(ffi: ffi.actorId)
        recordedAuthor = ffi.author.map(AuthorID.init(ffi:))
        sequenceNumber = ffi.seq
        startOp = ffi.startOp
        maxOp = ffi.maxOp
        message = ffi.message
        deps = ffi.deps.map(ChangeHash.init(bytes:))
        timestamp = changeDate(ffi.timestamp)
        bytes = Data(ffi.bytes)
        hash = ChangeHash(bytes: ffi.hash)
    }
}
