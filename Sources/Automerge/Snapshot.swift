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
/// Reading an earlier version takes longer than reading the latest.
public struct Snapshot: DocumentReader, Sendable {
    let core: Doc
    /// The version this reads.
    public let heads: Heads

    public var source: ReaderSource { ReaderSource(core: core, heads: heads.ffi) }

    /// The units that positions in text count in. ``save()`` doesn't store it.
    public var textEncoding: TextEncoding { core.textEncoding().textEncoding }

    // MARK: Copies

    /// Makes a document with the same history up to this version, and its own actor.
    public func fork() -> Document {
        // The document has this version, so its heads are valid.
        try! Document(core: core.fork(heads: heads.ffi))
    }

    /// The whole document as data, for ``Document/init(_:textEncoding:author:allowingMissingChanges:)``.
    public func save() -> Data {
        try! Data(core.save(heads: heads.ffi))
    }

    // MARK: History

    /// Whether this version includes all of another one.
    public func contains(_ other: Heads) -> Bool {
        core.covers(heads: heads.ffi, hashes: other.ffi)
    }

    /// An earlier version of the same document.
    public func snapshot(at heads: Heads) throws(AutomergeError) -> Snapshot {
        guard contains(heads), let latest = core.latest(hashes: heads.ffi) else { throw .unknownHeads }
        return Snapshot(core: core, heads: Heads(ffi: latest))
    }

    /// The changes in this version that aren't in an earlier one, oldest first.
    public func changes(since earlier: Heads = .empty) throws(AutomergeError) -> [ChangeMetadata] {
        try engine { try core.changesMetadata(since: known(earlier), heads: heads.ffi) }.map(ChangeMetadata.init)
    }

    /// One change with its bytes, or `nil` if the document doesn't have it.
    public func change(_ hash: ChangeHash) -> Change? {
        core.changeByHash(hash: hash.bytes).map(Change.init)
    }

    /// The changes in this version that aren't in an earlier one, as data for ``Document/apply(_:)``.
    public func encodedChanges(since earlier: Heads = .empty) throws(AutomergeError) -> Data {
        try Data(engine { try core.encodeChanges(since: known(earlier), heads: heads.ffi) })
    }

    /// The steps from another version to this one. The other version can be later.
    public func patches(from other: Heads) throws(AutomergeError) -> [Patch] {
        try core.difference(before: known(other), after: heads.ffi).map(Patch.init(ffi:))
    }

    /// The steps from another version to this one in one object, and in the objects inside it if `recursive`.
    public func patches<Kind>(
        from other: Heads, in object: ObjectID<Kind>, recursive: Bool = true
    ) throws(AutomergeError) -> [Patch] {
        try engine {
            try core.objectDifference(
                obj: object.bytes, before: known(other), after: heads.ffi, recursive: recursive
            )
        }.map(Patch.init(ffi:))
    }

    /// The engine ignores versions it doesn't have, which would give a wrong answer instead of an error.
    private func known(_ heads: Heads) throws(AutomergeError) -> [[UInt8]] {
        guard core.hasChanges(hashes: heads.ffi) else { throw .unknownHeads }
        return heads.ffi
    }

    // MARK: People

    /// Everyone who has an author ID in the document.
    public var authors: [AuthorID] { core.authors().map(AuthorID.init(ffi:)) }

    /// The author that an actor's changes belong to, if they name one.
    public func author(of actor: ActorID) -> AuthorID? {
        core.authorForActor(actor: [UInt8](actor.data)).map(AuthorID.init(ffi:))
    }

    public func actors(of author: AuthorID) -> [ActorID] {
        core.actorsForAuthor(author: [UInt8](author.data)).map(ActorID.init(ffi:))
    }
}

#if canImport(CoreTransferable)
extension UTType {
    /// A saved Automerge document.
    @available(macOS 11.0, iOS 14.0, *)
    public static var automerge: UTType {
        UTType(importedAs: "com.github.automerge", conformingTo: .data)
    }
}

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
