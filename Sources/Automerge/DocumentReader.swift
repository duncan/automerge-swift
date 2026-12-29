import AutomergeUniffi
import Foundation

/// Reads a document: a ``Snapshot`` reads one version, and a ``Transaction`` reads the version it's making.
///
/// Write a function that only reads as an extension of this protocol, so that it works on both:
///
/// ```swift
/// extension DocumentReader where Self: ~Copyable {
///     func title() throws -> String? {
///         try self["title"]?.stringValue
///     }
/// }
/// ```
///
/// Reading throws ``AutomergeError/unknownObject`` if the object isn't in the document. A snapshot reads an
/// object that was made after it as empty, except in ``object(_:)``, which throws. Positions in text count in the
/// document's ``TextEncoding``.
///
/// Only ``Snapshot`` and ``Transaction`` can conform.
public protocol DocumentReader: ~Copyable {
    /// Hidden from clients, because a copy of a transaction's source could read its edits after it's gone.
    @_spi(AutomergeInternals) var _source: ReaderSource { get }
}

extension DocumentReader where Self: ~Copyable {
    @available(*, unavailable, message: "Only Snapshot and Transaction can conform to DocumentReader")
    @_spi(AutomergeInternals) public var _source: ReaderSource {
        fatalError("Only Snapshot and Transaction can conform to DocumentReader")
    }
}

/// What a ``DocumentReader`` reads from.
@_spi(AutomergeInternals) public struct ReaderSource {
    let core: Doc
    /// The version to read, or `nil` for the current one with its open transaction.
    let heads: [[UInt8]]?
}

extension DocumentReader where Self: ~Copyable {
    /// The units that positions in text count in. The document's data doesn't store this.
    public var textEncoding: TextEncoding { _source.core.textEncoding().textEncoding }

    // MARK: Maps

    /// The value at a key, or `nil` if there isn't one. If values conflict, this is the one that every copy picks.
    public subscript(key: String, in map: MapID = .root) -> Value? {
        get throws(AutomergeError) {
            let (core, heads) = (_source.core, _source.heads)
            return try engine {
                if let heads { return try core.getAtInMap(obj: map.bytes, key: key, heads: heads) }
                return try core.getInMap(obj: map.bytes, key: key)
            }.map(Value.init(ffi:))
        }
    }

    /// Every value at a key, oldest first. The last is the one that the subscript returns.
    public func candidates(_ key: String, in map: MapID = .root) throws(AutomergeError) -> [Candidate] {
        let source = _source
        return try engine { try source.core.candidatesInMap(obj: map.bytes, key: key, heads: source.heads) }
            .map(Candidate.init(ffi:))
    }

    /// The map's keys, sorted.
    public func keys(in map: MapID = .root) throws(AutomergeError) -> [String] {
        try entries(in: map).map(\.key)
    }

    /// The map's keys and values, sorted by key.
    public func entries(in map: MapID = .root) throws(AutomergeError) -> [(key: String, value: Value)] {
        let (core, heads) = (_source.core, _source.heads)
        return try engine {
            try heads.map { try core.mapEntriesAt(obj: map.bytes, heads: $0) } ?? core.mapEntries(obj: map.bytes)
        }.map { ($0.key, Value(ffi: $0.value)) }
    }

    /// The entries with keys in a range, sorted by key, without reading the rest of the map.
    ///
    /// Keys that start with a date or a path sort together, so a range can read one group of them:
    ///
    /// ```swift
    /// let october = try snapshot.entries("2026-10-01" ..< "2026-11-01", in: journal)
    /// ```
    ///
    /// Keys are compared by their UTF-8 bytes, the order that ``entries(in:)`` lists them in. Swift orders a few strings
    /// differently, those that can be written with different Unicode scalars.
    public func entries(
        _ keys: Range<String>, in map: MapID = .root
    ) throws(AutomergeError) -> [(key: String, value: Value)] {
        try entries(from: keys.lowerBound, to: keys.upperBound, map)
    }

    /// The entries with a key and those after it, sorted by key, without reading the rest of the map.
    ///
    /// Keys are compared by their UTF-8 bytes.
    public func entries(
        _ keys: PartialRangeFrom<String>, in map: MapID = .root
    ) throws(AutomergeError) -> [(key: String, value: Value)] {
        try entries(from: keys.lowerBound, to: nil, map)
    }

    private func entries(
        from start: String, to end: String?, _ map: MapID
    ) throws(AutomergeError) -> [(key: String, value: Value)] {
        let source = _source
        return try engine {
            try source.core.mapEntriesInRange(obj: map.bytes, start: start, end: end, heads: source.heads)
        }.map { ($0.key, Value(ffi: $0.value)) }
    }

    // MARK: Lists

    /// The value at a position in a list, or `nil` past its end.
    public subscript(index: Int, in list: ListID) -> Value? {
        get throws(AutomergeError) { try element(index, list.bytes) }
    }

    /// The character at a position in text as a string scalar, a block marker as its map, or `nil` past the end.
    public subscript(index: Int, in text: TextID) -> Value? {
        get throws(AutomergeError) { try element(index, text.bytes) }
    }

    private func element(_ index: Int, _ object: [UInt8]) throws(AutomergeError) -> Value? {
        let (core, heads) = (_source.core, _source.heads)
        let index = try offset(index)
        return try engine {
            if let heads { return try core.getAtInList(obj: object, index: index, heads: heads) }
            return try core.getInList(obj: object, index: index)
        }.map(Value.init(ffi:))
    }

    /// Every value at a position in a list, oldest first. The last is the one that the subscript returns.
    public func candidates(at index: Int, in list: ListID) throws(AutomergeError) -> [Candidate] {
        let source = _source
        let index = try offset(index)
        return try engine { try source.core.candidatesInList(obj: list.bytes, index: index, heads: source.heads) }
            .map(Candidate.init(ffi:))
    }

    public func values(in list: ListID) throws(AutomergeError) -> [Value] {
        let (core, heads) = (_source.core, _source.heads)
        return try engine {
            try heads.map { try core.valuesAt(obj: list.bytes, heads: $0) } ?? core.values(obj: list.bytes)
        }.map(Value.init(ffi:))
    }

    /// The values in a range, which is cut to the list's length, without reading the rest of the list.
    public func values(_ range: Range<Int>, in list: ListID) throws(AutomergeError) -> [Value] {
        let source = _source
        let (start, end) = try (offset(range.lowerBound), offset(range.upperBound))
        return try engine {
            try source.core.valuesInRange(obj: list.bytes, start: start, end: end, heads: source.heads)
        }.map(Value.init(ffi:))
    }

    // MARK: Whole values

    /// The map with everything in it, as plain values.
    ///
    /// Text comes without its marks, and a block marker in it as the object replacement character, `U+FFFC`. To copy
    /// rich text, use ``spans(in:)`` and ``Transaction/update(_:to:expand:expandByMark:)``. To copy a document with its
    /// history, use ``Snapshot/fork()``.
    ///
    /// Throws ``AutomergeError/equivalentKeys(_:)`` if a map has two keys that a Swift dictionary can't tell apart.
    public func contents(of map: MapID = .root) throws(AutomergeError) -> [String: AutomergeValue] {
        guard case let .map(fields) = try tree(map.bytes) else { throw .wrongObjectType }
        return fields
    }

    /// The list with everything in it.
    public func contents(of list: ListID) throws(AutomergeError) -> [AutomergeValue] {
        guard case let .list(values) = try tree(list.bytes) else { throw .wrongObjectType }
        return values
    }

    /// The value with everything in it.
    public func contents(of value: Value) throws(AutomergeError) -> AutomergeValue {
        switch value {
        case let .map(id): try tree(id.bytes)
        case let .list(id): try tree(id.bytes)
        case let .text(id): try tree(id.bytes)
        case let .scalar(value): .scalar(value)
        }
    }

    private func tree(_ object: [UInt8]) throws(AutomergeError) -> AutomergeValue {
        let source = _source
        return try AutomergeValue(ffi: engine { try source.core.hydrate(obj: object, heads: source.heads) })
    }

    // MARK: Any object

    /// The object with its kind, for an ID that doesn't say it, such as one from a ``Patch`` or one that you saved.
    ///
    /// ```swift
    /// if let text = try snapshot.object(patch.object).textID {
    ///     print(try snapshot.string(of: text))
    /// }
    /// ```
    ///
    /// Throws ``AutomergeError/unknownObject`` if the document doesn't have the object, or if this is a snapshot of a
    /// version from before it was made.
    public func object(_ id: AnyObjectID) throws(AutomergeError) -> Value {
        let (core, heads) = (_source.core, _source.heads)
        let kind = try engine {
            try heads.map { try core.objectTypeAt(obj: id.bytes, heads: $0) } ?? core.objectType(obj: id.bytes)
        }
        return Value(ffi: .object(typ: kind, id: id.bytes))
    }

    /// The number of keys in the map.
    public func count(of map: MapID = .root) throws(AutomergeError) -> Int { try length(map.bytes, .map) }

    /// The number of elements in the list, or the length of the text in the document's ``TextEncoding``.
    public func count<Kind: SequenceObject>(of object: ObjectID<Kind>) throws(AutomergeError) -> Int {
        try length(object.bytes, Kind.self == TextObject.self ? .text : .list)
    }

    private func length(_ object: [UInt8], _ kind: ObjType) throws(AutomergeError) -> Int {
        let (core, heads) = (_source.core, _source.heads)
        // The engine gives an unknown object no length instead of an error.
        guard try engine({ try core.objectType(obj: object) }) == kind else { throw .wrongObjectType }
        return Int(heads.map { core.lengthAt(obj: object, heads: $0) } ?? core.length(obj: object))
    }

    /// The steps from the root to the object.
    public func path<Kind>(to object: ObjectID<Kind>) throws(AutomergeError) -> [PathElement] {
        let source = _source
        return try engine { try source.core.path(obj: object.bytes, heads: source.heads) }.map(PathElement.init(ffi:))
    }

    // MARK: Text

    /// The text without its marks. A block marker reads as the object replacement character, `U+FFFC`.
    public func string(of text: TextID) throws(AutomergeError) -> String {
        let (core, heads) = (_source.core, _source.heads)
        return try engine {
            try heads.map { try core.textAt(obj: text.bytes, heads: $0) } ?? core.text(obj: text.bytes)
        }
    }

    /// The text in runs with the same marks, and its block markers.
    ///
    /// Throws ``AutomergeError/equivalentKeys(_:)`` if two marks on a run have names that a Swift dictionary can't tell
    /// apart. ``marks(in:)`` returns both.
    public func spans(in text: TextID) throws(AutomergeError) -> [Span] {
        let (core, heads) = (_source.core, _source.heads)
        return try engine {
            try heads.map { try core.spansAt(obj: text.bytes, heads: $0) } ?? core.spans(obj: text.bytes)
        }.map(Span.init(ffi:))
    }

    public func marks(in text: TextID) throws(AutomergeError) -> [Mark] {
        let (core, heads) = (_source.core, _source.heads)
        return try engine {
            try heads.map { try core.marksAt(obj: text.bytes, heads: $0) } ?? core.marks(obj: text.bytes)
        }.map(Mark.init(ffi:))
    }

    /// The marks that cover an element, by name.
    public func marks(at index: Int, in text: TextID) throws(AutomergeError) -> [String: ScalarValue] {
        let source = _source
        let index = try offset(index)
        guard index < (try count(of: text)) else { throw .indexOutOfRange }
        let marks = try engine {
            try source.core.marksAtIndex(obj: text.bytes, index: index, heads: source.heads)
        }.map(Mark.init(ffi:))
        return try marksByName(marks.map { ($0.name, $0.value) })
    }

    /// The fields of the block marker at a position, or `nil` if there's a character there.
    public func block(at index: Int, in text: TextID) throws(AutomergeError) -> [String: AutomergeValue]? {
        let (core, heads) = (_source.core, _source.heads)
        let index = try offset(index)
        return try engine {
            if let heads { return try core.getBlockAt(obj: text.bytes, index: index, heads: heads) }
            return try core.getBlock(obj: text.bytes, index: index)
        }.map(fields(ffi:))
    }

    // MARK: Positions that survive edits

    /// A cursor that stays with the element at a position as others edit around it.
    ///
    /// At or past the end, this gives ``Cursor/end``, which stays at the end as the object grows. It doesn't throw. At 0,
    /// it stays with the first element. For the start whatever is inserted there, use ``Cursor/start``.
    ///
    /// - Parameters:
    ///   - index: A list index or a text offset in the document’s ``TextEncoding``.
    ///   - object: The list or text in which to track the position.
    ///   - bias: Which neighbor the cursor follows if its element is deleted.
    public func cursor<Kind: SequenceObject>(
        at index: Int, in object: ObjectID<Kind>, bias: CursorBias = .after
    ) throws(AutomergeError) -> Cursor {
        let (core, heads) = (_source.core, _source.heads)
        let index = try offset(index)
        return try Cursor(bytes: engine {
            try heads.map {
                try core.cursorAt(obj: object.bytes, position: index, heads: $0, moveCursor: bias.toFfi())
            } ?? core.cursor(obj: object.bytes, position: index, moveCursor: bias.toFfi())
        })
    }

    /// Where the cursor is now.
    public func position<Kind: SequenceObject>(
        of cursor: Cursor, in object: ObjectID<Kind>
    ) throws(AutomergeError) -> Int {
        let (core, heads) = (_source.core, _source.heads)
        return try Int(engine {
            try heads.map { try core.cursorPositionAt(obj: object.bytes, cursor: cursor.bytes, heads: $0) }
                ?? core.cursorPosition(obj: object.bytes, cursor: cursor.bytes)
        })
    }

    /// The IDs of the elements in a range, which is cut to the object's length.
    ///
    /// One text element can span several positions. See ``ElementID`` and <doc:EditingText>.
    public func elementIDs<Kind: SequenceObject>(
        _ range: Range<Int>, in object: ObjectID<Kind>
    ) throws(AutomergeError) -> [ElementID] {
        let (core, heads) = (_source.core, _source.heads)
        let (start, end) = try (offset(range.lowerBound), offset(range.upperBound))
        return try engine {
            try heads.map { try core.elementIdsAt(obj: object.bytes, start: start, end: end, heads: $0) }
                ?? core.elementIds(obj: object.bytes, start: start, end: end)
        }.map(ElementID.init(ffi:))
    }

    /// Where the element is, or `nil` if the object doesn't have it in this version.
    public func position<Kind: SequenceObject>(
        of element: ElementID, in object: ObjectID<Kind>
    ) throws(AutomergeError) -> Int? {
        let (core, heads) = (_source.core, _source.heads)
        let id = element.toFfi()
        return try engine {
            if let heads { return try core.elementPositionAt(obj: object.bytes, id: id, heads: heads) }
            return try core.elementPosition(obj: object.bytes, id: id)
        }.map { Int($0) }
    }
}
