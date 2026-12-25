import struct AutomergeUniffi.Stats

/// The size of a document's history, which determines how much memory and storage it needs.
public struct DocumentStatistics: Equatable, Hashable, Sendable {
    /// The number of changes in the document.
    public let changes: Int
    /// The number of operations in those changes, and in any open edits.
    ///
    /// This counts everything that ever happened, such as text that was later deleted.
    public let operations: Int
    /// The number of actors that made the changes.
    public let actors: Int

    init(_ ffi: AutomergeUniffi.Stats) {
        changes = Int(ffi.changes)
        operations = Int(ffi.operations)
        actors = Int(ffi.actors)
    }
}
