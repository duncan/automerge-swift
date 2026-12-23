import func AutomergeUniffi.cursorFromString
import func AutomergeUniffi.cursorToString
import enum AutomergeUniffi.MoveCursor
import enum AutomergeUniffi.Position

typealias FfiPosition = AutomergeUniffi.Position
typealias FfiMoveCursor = AutomergeUniffi.MoveCursor

/// A opaque type that represents a stable location of the character following the location reference at creation within an array or text object that adjusts with insertions and deletions to
/// maintain its relative position.
///
/// Create a cursor using ``Document/cursor(obj:position:)``, or ``Document/cursor(obj:position:heads:)`` to place a
/// cursor at the point in time indicated by the `heads` parameter.
/// Retrieve the position of the cursor reference from the document using ``Document/position(obj:cursor:)``, or use
/// ``Document/position(obj:cursor:heads:)`` to get the position at a previous point in time.
///
/// To save a cursor or send it to someone else, use its ``description``, or encode it with `Codable`. Automerge's
/// Rust and JavaScript libraries read and write the same form:
///
/// ```swift
/// let saved = cursor.description        // such as "6@aa"
/// let restored = Cursor(saved)
/// ```
///
/// A cursor belongs to one list or text object, and doesn't say which. Save the object's place in the document too,
/// and look the cursor up in a document that has the change that created its element. Otherwise
/// ``Document/position(obj:cursor:)`` throws an error. A cursor at the start or end of its object has no element, so
/// it gives a position in any object.
public struct Cursor: Equatable, Hashable, Sendable {
    var bytes: [UInt8]
}

extension Cursor: LosslessStringConvertible {
    /// The cursor in Automerge's form, which its Rust and JavaScript libraries also use.
    public var description: String {
        cursorToString(cursor: bytes)
    }

    /// Creates a cursor from its ``description``, or from a cursor written by Automerge's Rust or JavaScript library.
    ///
    /// - Returns: `nil` if the text isn't a cursor. A cursor that is well formed can still refer to an element that a
    ///   document doesn't have.
    public init?(_ description: String) {
        guard let bytes = cursorFromString(string: description) else {
            return nil
        }
        self.init(bytes: bytes)
    }
}

extension Cursor: Codable {
    /// Decodes a cursor from its ``description``.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let cursor = try Cursor(container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "The text isn't a cursor")
        }
        self = cursor
    }

    /// Encodes the cursor as its ``description``.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A type that indicates where a cursor goes when the element it refers to is deleted.
///
/// A cursor refers to one element of a list or text object, such as a character. While that element exists,
/// the cursor's position is the element's position. When it's deleted, the cursor moves to a neighboring
/// element:
///
/// ```swift
/// "ABC"   // a cursor at 1 refers to B
/// "AC"    // after deleting B, an .after cursor refers to C, at position 1,
///         // and a .before cursor refers to A, at position 0
/// ```
///
/// Choose ``after`` for the start of a selection or range and ``before`` for its end, so the range shrinks
/// rather than grows when the text at its edges is deleted. A cursor at the end of the object stays at the
/// end, whichever you choose.
///
/// A cursor stores only its element's identifier and this choice, not when you created it. So the neighbor can be
/// an element that someone added after you created the cursor.
public enum MoveCursor: Equatable, Hashable, Sendable {
    /// The cursor moves to an earlier element, or to the start of the object if there is none.
    ///
    /// It can pass over elements that were inserted just before the deleted one, and so land further back than the
    /// nearest one ([automerge#1843](https://github.com/automerge/automerge/issues/1843)).
    case before
    /// The cursor moves to the nearest later element, or to the end of the object if there is none.
    case after

    func toFfi() -> FfiMoveCursor {
        switch self {
        case .before:
            return .before
        case .after:
            return .after
        }
    }
}

/// An umbrella type that represents a location within an array or text object.
///
/// ### See Also
/// - ``Document/cursor(obj:position:)``
/// - ``Document/cursor(obj:position:heads:)``
public enum Position {
    /// A stable location character or array position that follows that location regardless of Document changes.
    case cursor(Cursor)
    /// An absolute index position within an array or text object.
    case index(UInt64)
}

extension Position {
    func toFfi() -> FfiPosition {
        switch self {
        case let .cursor(cursor):
            return .cursor(position: cursor.bytes)
        case let .index(index):
            return .index(position: index)
        }
    }
}
