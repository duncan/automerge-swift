import AutomergeUniffi
import Foundation

/// Why an operation on a document failed.
public enum AutomergeError: Error, Hashable {
    /// The object isn't in this document.
    case unknownObject
    /// The object is another kind than the operation needs.
    ///
    /// IDs carry their kind, so this happens only when an ID comes from another document, or was saved and read back as
    /// another kind.
    case wrongObjectType
    /// A position is past the end of its object, or negative.
    case indexOutOfRange
    /// A position in text is inside a character that takes more than one unit in the document's ``TextEncoding``.
    case insideCharacter
    /// A map, or a run of marked text, has another key or mark name that's spelled with different Unicode scalars but is
    /// equal to this one in Swift, so a dictionary can't hold both. ``DocumentReader/entries(in:)`` and
    /// ``DocumentReader/marks(in:)`` return both.
    case equivalentKeys(String)
    /// The cursor points into another object, or into one that isn't in this document.
    case invalidCursor
    /// Only a counter can be incremented.
    case notACounter
    /// The document doesn't have that version, or not yet.
    case unknownHeads
    /// The actor already has different changes in the document.
    case actorInUse
    /// Automerge stores dates as 64-bit milliseconds, and this one doesn't fit.
    case dateOutOfRange
    /// The data isn't a document, is damaged, or needs changes that it doesn't have.
    case invalidDocument(String)
    /// The data isn't a list of encoded changes, or is damaged.
    case invalidChanges(String)
    /// The data isn't a sync message.
    case invalidSyncMessage(String)
    /// The data isn't an encoded sync state.
    case invalidSyncState(String)
    /// Automerge failed in a way that a caller isn't expected to cause.
    ///
    /// If this happens while a document merges, applies changes or receives a sync message, the document stays as it was.
    case unexpected(String)
}

extension AutomergeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unknownObject: "The object isn't in this document."
        case .wrongObjectType: "The object is another kind than this operation needs."
        case .indexOutOfRange: "The position is out of range."
        case .insideCharacter: "The position is inside a character."
        case let .equivalentKeys(key): "Two keys or mark names look the same: \(key)"
        case .invalidCursor: "The cursor doesn't belong to this object."
        case .notACounter: "The value isn't a counter."
        case .unknownHeads: "The document doesn't have that version."
        case .actorInUse: "The actor already has different changes in this document."
        case .dateOutOfRange: "Automerge can't store that date."
        case let .invalidDocument(reason): "The document can't be opened: \(reason)"
        case let .invalidChanges(reason): "The changes can't be read: \(reason)"
        case let .invalidSyncMessage(reason): "The sync message can't be read: \(reason)"
        case let .invalidSyncState(reason): "The sync state can't be read: \(reason)"
        case let .unexpected(reason): "Automerge failed unexpectedly: \(reason)"
        }
    }
}

/// Runs a call into the engine and turns what it throws into an ``AutomergeError``, so that the public API doesn't
/// depend on the engine's errors.
func engine<T>(_ body: () throws -> T) throws(AutomergeError) -> T {
    do {
        return try body()
    } catch {
        throw AutomergeError(engine: error)
    }
}

extension AutomergeError {
    init(engine error: any Error) {
        switch error {
        case let error as AutomergeError: self = error
        case let error as AutomergeUniffi.DocError:
            switch error {
            case .UnknownObject: self = .unknownObject
            case .WrongObjectType: self = .wrongObjectType
            case .InvalidIndex: self = .indexOutOfRange
            case .InsideCharacter: self = .insideCharacter
            case .InvalidCursor: self = .invalidCursor
            case .NotACounter: self = .notACounter
            case .UnknownHeads: self = .unknownHeads
            case .ActorInUse: self = .actorInUse
            case let .Internal(message): self = .unexpected(message)
            }
        case let AutomergeUniffi.LoadError.Internal(message): self = .invalidDocument(message)
        case let AutomergeUniffi.DecodeChangeError.Internal(message): self = .invalidChanges(message)
        case let AutomergeUniffi.DecodeChangeError.InvalidOperation(message): self = .invalidChanges(message)
        case let AutomergeUniffi.DecodeSyncStateError.Internal(message): self = .invalidSyncState(message)
        case let AutomergeUniffi.ReceiveSyncError.InvalidMessage(message): self = .invalidSyncMessage(message)
        case let AutomergeUniffi.ReceiveSyncError.Internal(message): self = .unexpected(message)
        // The engine throws only the errors above, or UniFFI's error for a Rust panic.
        default: self = .unexpected("\(error)")
        }
    }
}

/// Converts a position for the engine, which counts from zero in unsigned integers.
func offset(_ index: Int) throws(AutomergeError) -> UInt64 {
    guard let offset = UInt64(exactly: index) else { throw .indexOutOfRange }
    return offset
}
