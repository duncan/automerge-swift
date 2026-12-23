import struct AutomergeUniffi.Stats

/// The size of a document's history, which determines how much memory and storage it needs.
public struct DocumentStatistics: Equatable, Hashable, Sendable {
    /// The number of changes in the document.
    public let changes: UInt64
    /// The number of operations in those changes, and in any open edits.
    ///
    /// This counts everything that ever happened, such as text that was later deleted.
    public let operations: UInt64
    /// The number of actors that made the changes.
    public let actors: UInt64

    init(_ ffi: AutomergeUniffi.Stats) {
        changes = ffi.changes
        operations = ffi.operations
        actors = ffi.actors
    }
}
