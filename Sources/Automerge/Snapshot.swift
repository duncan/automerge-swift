import AutomergeUniffi
import Foundation
#if canImport(CoreTransferable)
import CoreTransferable
import os
import UniformTypeIdentifiers
#endif

/// One version of a document. It never changes, and you can read it from any thread.
///
/// Get one from ``Document/snapshot``, or an earlier version from ``Document/snapshot(at:)``. A snapshot is cheap: it
/// shares the document's storage, and keeps that storage alive. Editing the document doesn't change it, and it doesn't
/// see a transaction that's open.
///
/// See ``DocumentReader`` for subscripts, values, text and cursors. Reading an earlier version takes longer
/// than reading the latest.
public struct Snapshot: DocumentReader, Sendable {
    let core: Doc
    /// The version this reads.
    public let heads: Heads
    /// Who was making changes in the document when this was taken.
    let author: AuthorID?

    @_spi(AutomergeInternals) public var _source: ReaderSource { ReaderSource(core: core, heads: heads.ffi) }

    // MARK: Copies

    /// Makes a document with the same history up to this version, and its own actor. Its author is the one that the
    /// document had when you took the snapshot.
    public func fork() -> Document {
        // The document has this version, so its heads are valid.
        try! Document(core: core.fork(heads: heads.ffi, author: author.map { [UInt8]($0.data) }))
    }

    /// This version and its history as data, for ``Document/init(_:textEncoding:author:allowingMissingChanges:)``.
    public func save() -> Data {
        try! Data(core.save(heads: heads.ffi))
    }

    /// Makes a copy of this version and its history with the content replaced, such as to share with a bug report.
    ///
    /// Everything in the history is replaced, including values that were deleted or overwritten since:
    ///
    /// - Map keys, mark names, strings, text, bytes and change messages get other characters.
    /// - Numbers, counters, Booleans, dates and the times of changes become random. A Boolean can come out the same.
    /// - Actors get new IDs, so object IDs and change hashes are new too. No change has an author.
    ///
    /// > Important: This makes the content hard to read, but it isn't encryption. Look at the copy before you share it.
    ///
    /// These stay the same:
    ///
    /// - The structure: the objects, their kinds, the order of lists, where marks are, and which values are `nil`.
    /// - The length of every string, text, key and byte array in bytes.
    /// - Whitespace and ASCII control characters in strings, text and change messages, such as spaces, line breaks, tabs,
    ///   NUL and escape. So the length of each word shows.
    /// - Who edited what, in which order, as unnamed actors.
    /// - Which characters are equal, in keys and mark names, and among the characters in strings and text that aren't
    ///   ASCII. Each one always becomes the same other character, so someone could work out the original of text in a
    ///   script such as Cyrillic or Chinese, or of familiar keys.
    ///
    /// Each call gives a different result. The copy shares no history with the original, so don't merge them. It has no
    /// ``Document/author``, and the same ``Document/textEncoding`` as the original.
    ///
    /// A bug that depends on particular content might not happen in the copy, so check that it still does. With
    /// ``TextEncoding/graphemeCluster``, text can count more units than before, because the characters that replace a
    /// cluster might not form one.
    ///
    /// Twice as many changes take about four times as long. Several thousand take seconds, so don't call this on the main
    /// actor for a long history.
    public func anonymized() throws(AutomergeError) -> Document {
        try Document(core: engine { try core.anonymized(heads: heads.ffi) })
    }

    // MARK: History

    /// Whether this version includes all of another one.
    public func contains(_ other: Heads) -> Bool {
        core.covers(heads: heads.ffi, hashes: other.ffi)
    }

    /// An earlier version of the same document.
    public func snapshot(at heads: Heads) throws(AutomergeError) -> Snapshot {
        guard contains(heads), let latest = core.latest(hashes: heads.ffi) else { throw .unknownHeads }
        return Snapshot(core: core, heads: Heads(ffi: latest), author: author)
    }

    /// The changes in this version that aren't in another one, oldest first.
    ///
    /// Each names its author, so this gives everyone who had made a change by this version:
    ///
    /// ```swift
    /// let authors = Set(try snapshot.changes().compactMap(\.author))
    /// ```
    public func changes(since other: Heads = .empty) throws(AutomergeError) -> [ChangeMetadata] {
        try core.changesMetadata(since: known(other), heads: heads.ffi).map(ChangeMetadata.init)
    }

    /// The change that wrote a value, or `nil` if this version doesn't have it.
    ///
    /// Find who wrote each of the values in a conflict, and when:
    ///
    /// ```swift
    /// for candidate in try snapshot.candidates("shop") {
    ///     let change = snapshot.change(of: candidate.id)
    ///     print(candidate.value, change?.author, change?.timestamp)
    /// }
    /// ```
    ///
    /// For an element of a list or text, use its ``ElementID/operation``. A counter's change is the one that set it, not
    /// those that incremented it.
    public func change(of operation: OperationID) -> ChangeMetadata? {
        core.changeOfOperation(
            actor: [UInt8](operation.actor.data), counter: operation.counter, heads: heads.ffi
        ).map(ChangeMetadata.init)
    }

    /// The changes in this version that aren't in another one, as data for ``Document/apply(_:)``.
    public func encodedChanges(since other: Heads = .empty) throws(AutomergeError) -> Data {
        try Data(core.encodeChanges(since: known(other), heads: heads.ffi))
    }

    /// The steps from another version to this one. The other version can be later.
    public func patches(from other: Heads) throws(AutomergeError) -> [Patch] {
        try Patch.patches(ffi: engine { try core.difference(before: known(other), after: heads.ffi) })
    }

    /// The steps from another version to this one in one object, and in the objects inside it if `recursive`.
    public func patches<Kind>(
        from other: Heads, in object: ObjectID<Kind>, recursive: Bool = true
    ) throws(AutomergeError) -> [Patch] {
        try Patch.patches(ffi: engine {
            try core.objectDifference(
                obj: object.bytes, before: known(other), after: heads.ffi, recursive: recursive
            )
        })
    }

    /// The engine ignores versions it doesn't have, which would give a wrong answer instead of an error.
    private func known(_ heads: Heads) throws(AutomergeError) -> [[UInt8]] {
        guard core.hasChanges(hashes: heads.ffi) else { throw .unknownHeads }
        return heads.ffi
    }
}

#if canImport(CoreTransferable)
@available(macOS 11.0, iOS 14.0, *)
extension UTType {
    /// A saved Automerge document.
    public static var automerge: UTType {
        UTType(importedAs: "com.github.automerge", conformingTo: .data)
    }
}

/// Drags, copies and shares a snapshot as a saved document.
///
/// A saved document doesn't record its ``TextEncoding``, so a snapshot that arrives this way always uses the default one.
/// To choose another, receive the data yourself and pass it to
/// ``Document/init(_:textEncoding:author:allowingMissingChanges:)``.
@available(macOS 13.0, iOS 16.0, *)
extension Snapshot: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .automerge) { $0.save() } importing: { data in
            do {
                return try Document(data).snapshot
            } catch {
                // Core Transferable replaces this error with its own, which doesn't say what went wrong.
                Logger(subsystem: "Automerge", category: "Document")
                    .error("Error decoding transferred Automerge data: \(error, privacy: .public)")
                throw error
            }
        }
    }
}
#endif
