import AutomergeUniffi
import Foundation

/// The copy of a document that you change.
///
/// Read it through its ``snapshot`` and edit it in a transaction:
///
/// ```swift
/// let document = Document()
/// let body = try document.change { edit in
///     try edit.set("title", to: "Shopping")
///     return try edit.makeText("body", "Milk")
/// }.result
/// print(try document.snapshot.string(of: body)) // "Milk"
/// ```
///
/// A document isn't `Sendable`, so the compiler keeps it on one actor. Send a ``Snapshot`` elsewhere instead, and
/// ``Snapshot/fork()`` it to edit a copy.
///
/// While a transaction is open, ``snapshot`` is still the last committed version. Merging, applying changes or opening
/// a second transaction then is a programming error, and stops the app.
public final class Document {
    let core: Doc
    /// The last committed version.
    public private(set) var heads: Heads
    private var isEditing = false
    private let observers = Observers()

    init(core: Doc) {
        self.core = core
        heads = Heads(ffi: core.heads())
    }

    deinit { observers.finish() }

    // MARK: Creating documents

    /// Creates an empty document.
    ///
    /// - Parameters:
    ///   - textEncoding: The units that positions in text count in. The document's data doesn't store this.
    ///   - author: The person making changes in this copy, stored with them.
    public convenience init(textEncoding: TextEncoding = .unicodeScalar, author: AuthorID? = nil) {
        self.init(core: .newWithTextEncoding(
            textEncoding: textEncoding.ffi_textEncoding, author: author.map { [UInt8]($0.data) }
        ))
    }

    /// Opens a saved document.
    ///
    /// - Parameters:
    ///   - data: Bytes from ``save()`` or ``Snapshot/save()``.
    ///   - textEncoding: The units that positions in text count in. The document's data doesn't store this.
    ///   - author: The person making changes in this copy, stored with them.
    ///   - allowingMissingChanges: Opens what can be read if the data needs changes that it doesn't have, instead of
    ///     throwing.
    public convenience init(
        _ data: Data, textEncoding: TextEncoding = .unicodeScalar, author: AuthorID? = nil,
        allowingMissingChanges: Bool = false
    ) throws(AutomergeError) {
        try self.init(core: engine {
            try .loadWithTextEncoding(
                bytes: [UInt8](data), textEncoding: textEncoding.ffi_textEncoding,
                author: author.map { [UInt8]($0.data) }, allowMissingChanges: allowingMissingChanges
            )
        })
    }

    /// Recovers what it can from a saved document that doesn't open.
    ///
    /// The result is a new document with a single change. It has none of the original's history, marks or conflicting
    /// values. Save it separately and keep the original until you’ve inspected the recovered copy.
    /// Merging it with the original or its peers duplicates content because they share no history.
    public static func rescue(
        _ data: Data, textEncoding: TextEncoding = .unicodeScalar, author: AuthorID? = nil
    ) throws(AutomergeError) -> Document {
        let core = try engine {
            try Doc.rescue(
                bytes: [UInt8](data), textEncoding: textEncoding.ffi_textEncoding, author: author.map { [UInt8]($0.data) }
            )
        }
        core.commitWith(msg: "Rescued from a document that failed to load", time: changeTime(Date()))
        return Document(core: core)
    }

    // MARK: Reading

    /// The last committed version. Taking a snapshot is cheap.
    public var snapshot: Snapshot { Snapshot(core: core, heads: heads, author: author) }

    /// An earlier version.
    public func snapshot(at heads: Heads) throws(AutomergeError) -> Snapshot {
        guard let latest = core.latest(hashes: heads.ffi) else { throw .unknownHeads }
        return Snapshot(core: core, heads: Heads(ffi: latest), author: author)
    }

    /// The whole document as data, with the changes that are waiting for others to arrive.
    ///
    /// ``Snapshot/save()`` leaves those out. Use this one to store the copy that you sync. ``events()`` doesn't report a
    /// change that has to wait, so if ``missingChanges(for:)`` isn't empty after you apply changes, save again.
    public func save() -> Data { Data(core.saveAll()) }

    /// The units that positions in text count in.
    public var textEncoding: TextEncoding { core.textEncoding().textEncoding }

    public var statistics: DocumentStatistics { DocumentStatistics(core.stats()) }

    // MARK: Editing

    /// Edits the document. The edits become one change if the closure returns, and leave nothing behind if it throws.
    ///
    /// - Parameters:
    ///   - message: A note to store with the change.
    ///   - date: When the change was made, stored in seconds, or `nil` to leave it out.
    ///   - edits: The closure that edits the transaction. Throw to roll back all its edits.
    /// - Returns: What the closure returned, and what changed.
    @discardableResult
    public func change<Result, Failure: Error>(
        message: String? = nil, at date: Date? = Date(),
        _ edits: (inout Transaction) throws(Failure) -> Result
    ) throws(Failure) -> Committed<Result> {
        var transaction = begin()
        let result = try transaction.lend(edits)
        return Committed(result: result, event: transaction.commit(message: message, at: date))
    }

    /// Opens a transaction that lasts across calls, such as while someone types.
    ///
    /// Call ``Transaction/commit(message:at:)`` to keep its edits. Dropping it rolls it back.
    public func begin() -> Transaction {
        requireNoTransaction()
        isEditing = true
        return Transaction(self)
    }

    @discardableResult
    func transactionEnded(origin: ChangeEvent.Origin = .local) -> ChangeEvent {
        isEditing = false
        let before = heads
        heads = Heads(ffi: core.heads())
        let event = ChangeEvent(core: core, author: author, before: before, after: heads, origin: origin)
        if !event.isEmpty { observers.send(event) }
        return event
    }

    package func requireNoTransaction(_ function: StaticString = #function) {
        precondition(!isEditing, "\(function) needs the document's open transaction to end first")
    }

    /// Adds a change without edits, such as to record that everyone's work so far has been seen.
    @discardableResult
    public func addEmptyChange(message: String? = nil, at date: Date? = Date()) -> ChangeEvent {
        requireNoTransaction()
        _ = core.emptyChange(msg: message, time: changeTime(date))
        return transactionEnded()
    }

    // MARK: Other people's changes

    /// Merges another copy's version into this one.
    @discardableResult
    public func merge(_ other: Snapshot) throws(AutomergeError) -> ChangeEvent {
        requireNoTransaction()
        return try receive { try core.merge(other: other.core, heads: other.heads.ffi) }
    }

    /// Applies changes from ``Snapshot/encodedChanges(since:)``.
    ///
    /// Changes that need others the document doesn't have wait until those arrive.
    ///
    /// If any of the data is damaged or cut short, this throws ``AutomergeError/invalidChanges(_:)`` and the document
    /// stays as it was. To keep the changes before the damage, use ``applyChangesBeforeDamage(_:)``.
    @discardableResult
    public func apply(_ encodedChanges: Data) throws(AutomergeError) -> ChangeEvent {
        requireNoTransaction()
        return try receive { try readingChanges { try core.applyEncodedChanges(data: [UInt8](encodedChanges)) } }
    }

    /// Applies the changes that come before any damage, such as from a file whose last write was interrupted.
    ///
    /// Nothing after the damage is applied, even if it's good. Get those changes again from where they came from.
    ///
    /// - Returns: What changed, and an ``AutomergeError/invalidChanges(_:)`` that describes the damage, or `nil` if the
    ///   document took in all of the data.
    public func applyChangesBeforeDamage(
        _ encodedChanges: Data
    ) throws(AutomergeError) -> (event: ChangeEvent, damage: AutomergeError?) {
        requireNoTransaction()
        var damage: String?
        let event = try receive {
            damage = try readingChanges { try core.applyChangesBeforeDamage(data: [UInt8](encodedChanges)) }
        }
        return (event, damage.map(AutomergeError.invalidChanges))
    }

    private func readingChanges<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let DocError.Internal(reason) {
            throw AutomergeError.invalidChanges(reason)
        }
    }

    /// Merges a fork that holds this app's own edits.
    package func merge(_ fork: Snapshot, origin: ChangeEvent.Origin) throws(AutomergeError) -> ChangeEvent {
        requireNoTransaction()
        return try receive(origin) { try core.merge(other: fork.core, heads: fork.heads.ffi) }
    }

    private func receive(
        _ origin: ChangeEvent.Origin = .remote, _ body: () throws -> Void
    ) throws(AutomergeError) -> ChangeEvent {
        do {
            try body()
        } catch {
            // Some of a merge or sync message can have arrived before the error.
            transactionEnded(origin: origin)
            throw AutomergeError(engine: error)
        }
        return transactionEnded(origin: origin)
    }

    /// Changes that others refer to and this document doesn't have.
    public func missingChanges(for heads: Heads = .empty) -> Set<ChangeHash> {
        Set(core.missingDeps(heads: heads.ffi).map(ChangeHash.init(bytes:)))
    }

    // MARK: Syncing

    /// The next message for a peer, or `nil` if there's nothing to say until it answers.
    public func syncMessage(for peer: SyncState) -> Data? {
        core.generateSyncMessage(state: peer.ffi_state).map { Data($0) }
    }

    /// Takes in a message from a peer.
    @discardableResult
    public func receiveSyncMessage(
        _ message: Data, from peer: SyncState
    ) throws(AutomergeError) -> ChangeEvent {
        requireNoTransaction()
        return try receive { try core.receiveSyncMessage(state: peer.ffi_state, msg: [UInt8](message)) }
    }

    /// Whether the peer has every change in this document.
    public func isSynced(with peer: SyncState) -> Bool {
        core.hasOurChanges(state: peer.ffi_state)
    }

    // MARK: Who makes the changes

    /// The actor that makes changes in this copy.
    ///
    /// Every copy has its own. Two copies that change with the same actor can't merge.
    public var actor: ActorID { ActorID(ffi: core.actorId()) }

    /// Sets the actor. Automerge picks a unique one, so only tests and tools need this.
    public func setActor(_ actor: ActorID) throws(AutomergeError) {
        requireNoTransaction()
        try engine { try core.setActor(actor: [UInt8](actor.data)) }
    }

    /// The person making changes in this copy. Setting it to someone else also gives the copy a new actor.
    public var author: AuthorID? {
        get { core.author().map(AuthorID.init(ffi:)) }
        set {
            requireNoTransaction()
            core.setAuthor(author: newValue.map { [UInt8]($0.data) })
        }
    }

    /// Everyone who has made a change that the document has, whichever version it's in.
    ///
    /// For the authors in one version, use ``Snapshot/changes(since:)``.
    public var authors: [AuthorID] { core.authors().map(AuthorID.init(ffi:)) }

    /// The author that an actor's changes belong to, if they name one.
    public func author(of actor: ActorID) -> AuthorID? {
        core.authorForActor(actor: [UInt8](actor.data)).map(AuthorID.init(ffi:))
    }

    /// The actors that an author has made changes with.
    public func actors(of author: AuthorID) -> [ActorID] {
        core.actorsForAuthor(author: [UInt8](author.data)).map(ActorID.init(ffi:))
    }

    // MARK: Finding a change

    /// One change with its bytes, or `nil` if the document doesn't have it.
    public func change(with hash: ChangeHash) -> Change? {
        core.changeByHash(hash: hash.bytes).map(Change.init)
    }

    // MARK: Observing

    /// Every change from now on, in order, once each.
    ///
    /// Each call returns a separate stream. It ends when the document goes away. A stream
    /// keeps the changes that you haven't read yet, and each one keeps the document's storage in memory.
    public func events() -> AsyncStream<ChangeEvent> { observers.stream() }
}

/// What a commit or merge did to a document.
public struct ChangeEvent: Sendable {
    public enum Origin: Hashable, Sendable {
        /// A transaction in this document.
        case local
        /// A merge, applied changes, or a sync message.
        case remote
    }

    let core: Doc
    let author: AuthorID?
    public let before: Heads
    public let after: Heads
    public let origin: Origin

    /// Whether the document stayed the same.
    public var isEmpty: Bool { before == after }

    /// The document after the change.
    public var snapshot: Snapshot { Snapshot(core: core, heads: after, author: author) }

    /// The steps from the version before to the one after. This compares the versions each time you call it.
    ///
    /// This throws only if Automerge fails unexpectedly.
    public func patches() throws(AutomergeError) -> [Patch] {
        isEmpty ? [] : try Patch.patches(ffi: engine { try core.difference(before: before.ffi, after: after.ffi) })
    }

    /// The steps in one object, and in the objects inside it if `recursive`.
    public func patches<Kind>(
        in object: ObjectID<Kind>, recursive: Bool = true
    ) throws(AutomergeError) -> [Patch] {
        try snapshot.patches(from: before, in: object, recursive: recursive)
    }
}

/// What ``Document/change(message:at:_:)`` did.
public struct Committed<Result> {
    /// What the closure returned.
    public let result: Result
    public let event: ChangeEvent
}

extension Committed: Sendable where Result: Sendable {}

/// The streams from ``Document/events()``. A stream can end on any thread, so this has a lock.
private final class Observers: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<ChangeEvent>.Continuation] = [:]

    func stream() -> AsyncStream<ChangeEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: ChangeEvent.self)
        let id = UUID()
        lock.withLock { continuations[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            _ = lock.withLock { self.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func send(_ event: ChangeEvent) {
        for continuation in lock.withLock({ Array(continuations.values) }) { continuation.yield(event) }
    }

    func finish() {
        for continuation in lock.withLock({ Array(continuations.values) }) { continuation.finish() }
    }
}
