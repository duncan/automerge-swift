import AutomergeUniffi
import Foundation

/// The edits that will become one change to a document.
///
/// Edit a document inside ``Document/change(message:at:_:)``, or keep a transaction open across calls with
/// ``Document/begin()``. Reading a transaction shows its own edits. Other readers see them only after commit.
/// See ``DocumentReader`` for reads and <doc:EditingSafely> for rollback examples.
///
/// An edit that throws changes nothing. To undo several edits when one of them fails, make them in ``attempt(_:)``.
///
/// Dropping a transaction without calling ``commit(message:at:)`` rolls it back. Only the code that called
/// ``Document/begin()`` can end the transaction: doing it inside `change` or ``attempt(_:)`` stops the app.
///
/// A transaction keeps every edit in memory until it ends, with the text and values in it, so split a large import into
/// several changes.
public struct Transaction: DocumentReader, ~Copyable {
    let document: Document
    /// The edits so far. The engine can only roll back a whole transaction, so undoing part of one makes the rest
    /// again. The engine gives the same edits the same IDs.
    private var edits: [(Doc) throws -> Void] = []
    private var isFinished = false
    /// How many closures are using the transaction. They don't own it, so they can't end it.
    fileprivate(set) var borrowers = 0
    /// Tells whether a closure swapped the transaction for another one.
    private let id = Identity()

    private final class Identity: Sendable {}

    init(_ document: Document) {
        self.document = document
    }

    deinit {
        guard !isFinished else { return }
        _ = document.core.rollback()
        document.transactionEnded()
    }

    @_spi(AutomergeInternals) public var _source: ReaderSource { ReaderSource(core: document.core, heads: nil) }

    /// Makes the edits a change in the document.
    ///
    /// - Parameters:
    ///   - message: A note to store with the change.
    ///   - date: When the change was made, stored in seconds, or `nil` to leave it out.
    @discardableResult
    public consuming func commit(message: String? = nil, at date: Date? = Date()) -> ChangeEvent {
        requireOwner()
        isFinished = true
        document.core.commitWith(msg: message, time: changeTime(date))
        return document.transactionEnded()
    }

    /// Undoes every edit and ends the transaction. Letting go of a transaction does the same.
    public consuming func rollback() { requireOwner() }

    private func requireOwner(_ function: StaticString = #function) {
        precondition(borrowers == 0, "\(function) can't end a transaction from inside change or attempt")
    }

    /// Runs a closure that edits the transaction without owning it.
    mutating func lend<Result, Failure: Error>(
        _ edits: (inout Transaction) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        let id = id
        borrowers += 1
        defer {
            precondition(self.id === id, "The closure replaced its transaction with another one")
            borrowers -= 1
        }
        return try edits(&self)
    }

    /// Makes several edits, and undoes them all if the closure throws. Earlier edits stay.
    public mutating func attempt<Result, Failure: Error>(
        _ edits: (inout Transaction) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        let start = self.edits.count
        do {
            return try lend(edits)
        } catch {
            undo(to: start)
            throw error
        }
    }

    private mutating func undo(to count: Int) {
        _ = document.core.rollback()
        edits.removeSubrange(count...)
        for edit in edits {
            // The same edit already worked on the same document.
            do { try edit(document.core) } catch { fatalError("An edit failed when it was made again: \(error)") }
        }
    }

    private mutating func edit<T>(_ body: @escaping (Doc) throws -> T) throws(AutomergeError) -> T {
        do {
            let result = try body(document.core)
            edits.append { _ = try body($0) }
            return result
        } catch {
            // An edit with several steps can fail after the first.
            undo(to: edits.count)
            throw AutomergeError(engine: error)
        }
    }
}

// MARK: - Maps

extension Transaction {
    /// Sets a key to a value, with everything in it.
    ///
    /// This replaces an object that's already there, so changes that others make to the old one are lost. To change
    /// what's in it instead, use ``update(_:to:)-(MapID,_)``.
    public mutating func set(
        _ key: String, to value: AutomergeValue, in map: MapID = .root
    ) throws(AutomergeError) {
        let value = try value.toFfi()
        _ = try edit { try $0.putValueInMap(obj: map.bytes, key: key, value: value) }
    }

    /// Sets a key to a new map, and returns its ID.
    public mutating func makeMap(
        _ key: String, _ fields: [String: AutomergeValue] = [:], in map: MapID = .root
    ) throws(AutomergeError) -> MapID {
        try MapID(bytes: make(key, .map(fields), map))
    }

    /// Sets a key to a new list, and returns its ID.
    public mutating func makeList(
        _ key: String, _ values: [AutomergeValue] = [], in map: MapID = .root
    ) throws(AutomergeError) -> ListID {
        try ListID(bytes: make(key, .list(values), map))
    }

    /// Sets a key to new text, and returns its ID.
    public mutating func makeText(
        _ key: String, _ string: String = "", in map: MapID = .root
    ) throws(AutomergeError) -> TextID {
        try TextID(bytes: make(key, .text(string), map))
    }

    private mutating func make(
        _ key: String, _ value: AutomergeValue, _ map: MapID
    ) throws(AutomergeError) -> [UInt8] {
        let value = try value.toFfi()
        // Only a scalar has no ID.
        return try edit { try $0.putValueInMap(obj: map.bytes, key: key, value: value)! }
    }

    /// Removes a key. Does nothing if the map doesn't have it.
    public mutating func remove(_ key: String, from map: MapID = .root) throws(AutomergeError) {
        try edit { try $0.deleteInMap(obj: map.bytes, key: key) }
    }

    /// Adds to a counter. Increments that people make at the same time all count.
    public mutating func increment(
        _ key: String, by amount: Int64 = 1, in map: MapID = .root
    ) throws(AutomergeError) {
        try edit { try $0.incrementInMap(obj: map.bytes, key: key, by: amount) }
    }

    /// Makes the map's contents match, changing only what differs, so that other people's edits still merge.
    ///
    /// Keys that `fields` doesn't have are removed, and a counter gets the difference added to it. In lists, maps are
    /// matched by their `id` if they have one, and other elements by their whole value.
    ///
    /// Give each shared record a unique, stable, non-null scalar `id`. Without one, a nearby insertion can put
    /// someone else's edit on the wrong record.
    public mutating func update(_ map: MapID, to fields: [String: AutomergeValue]) throws(AutomergeError) {
        try matching { edit throws in try edit.match(map, fields, allowing: .anything) }
    }

    private mutating func matching(_ body: (inout Transaction) throws -> Void) throws(AutomergeError) {
        do { try attempt(body) } catch { throw AutomergeError(engine: error) }
    }
}

// MARK: - Lists

extension Transaction {
    /// Replaces the element at a position.
    public mutating func set(
        at index: Int, to value: AutomergeValue, in list: ListID
    ) throws(AutomergeError) {
        _ = try put(value, index, list, insert: false)
    }

    /// Inserts an element, moving those from the position on.
    public mutating func insert(
        _ value: AutomergeValue, at index: Int, in list: ListID
    ) throws(AutomergeError) {
        _ = try put(value, index, list, insert: true)
    }

    public mutating func append(_ value: AutomergeValue, to list: ListID) throws(AutomergeError) {
        try insert(value, at: count(of: list), in: list)
    }

    /// Inserts a new map, and returns its ID.
    public mutating func insertMap(
        _ fields: [String: AutomergeValue] = [:], at index: Int, in list: ListID
    ) throws(AutomergeError) -> MapID {
        try MapID(bytes: put(.map(fields), index, list, insert: true)!)
    }

    /// Inserts a new list, and returns its ID.
    public mutating func insertList(
        _ values: [AutomergeValue] = [], at index: Int, in list: ListID
    ) throws(AutomergeError) -> ListID {
        try ListID(bytes: put(.list(values), index, list, insert: true)!)
    }

    /// Inserts new text, and returns its ID.
    public mutating func insertText(
        _ string: String = "", at index: Int, in list: ListID
    ) throws(AutomergeError) -> TextID {
        try TextID(bytes: put(.text(string), index, list, insert: true)!)
    }

    private mutating func put(
        _ value: AutomergeValue, _ index: Int, _ list: ListID, insert: Bool
    ) throws(AutomergeError) -> [UInt8]? {
        let (value, index) = try (value.toFfi(), offset(index))
        return try edit { try $0.putValueInList(obj: list.bytes, index: index, value: value, insert: insert) }
    }

    /// Replaces a range of elements with scalars. The numbers of old and new elements can differ.
    public mutating func replace(
        _ range: Range<Int>, with values: [ScalarValue], in list: ListID
    ) throws(AutomergeError) {
        try replace(range, in: list) { try values.map { try .scalar(value: $0.toFfi()) } }
    }

    /// Replaces a range of elements with values, and everything in them. The numbers of old and new elements can differ.
    ///
    /// An empty range inserts. If one of the values can't be stored, this throws and changes nothing.
    // Without the attribute, a literal such as `[]` or `[.int(1)]` could be either type.
    @_disfavoredOverload
    public mutating func replace(
        _ range: Range<Int>, with values: [AutomergeValue], in list: ListID
    ) throws(AutomergeError) {
        try replace(range, in: list) { try values.map { try $0.toFfi() } }
    }

    private mutating func replace(
        _ range: Range<Int>, in list: ListID, with values: () throws -> [HydratedValue]
    ) throws(AutomergeError) {
        let start = try offset(range.lowerBound)
        let count = try count(of: list)
        guard range.upperBound <= count else { throw .indexOutOfRange }
        let values = try engine(values)
        try edit { try $0.splice(obj: list.bytes, start: start, delete: Int64(range.count), values: values) }
    }

    public mutating func remove(at index: Int, from list: ListID) throws(AutomergeError) {
        let index = try offset(index)
        try edit { try $0.deleteInList(obj: list.bytes, index: index) }
    }

    public mutating func remove(_ range: Range<Int>, from list: ListID) throws(AutomergeError) {
        try replace(range, with: [], in: list)
    }

    /// Adds to a counter in a list. Increments that people make at the same time all count.
    public mutating func increment(
        at index: Int, by amount: Int64 = 1, in list: ListID
    ) throws(AutomergeError) {
        let index = try offset(index)
        try edit { try $0.incrementInList(obj: list.bytes, index: index, by: amount) }
    }

    /// Makes the list's contents match, changing only what differs, so that other people's edits still merge.
    ///
    /// Maps are matched by their `id` if they have one, and other elements by their whole value. An element that moves is
    /// removed and inserted again, which loses the changes that others make to it at the same time.
    ///
    /// Give each shared record a unique, stable, non-null scalar `id`. Without one, a nearby insertion can put
    /// someone else's edit on the wrong record.
    public mutating func update(_ list: ListID, to values: [AutomergeValue]) throws(AutomergeError) {
        try matching { edit throws in try edit.match(list, values, allowing: .anything) }
    }
}

// MARK: - Text

extension Transaction {
    /// Replaces a range of text. An empty range inserts.
    ///
    /// Throws ``AutomergeError/insideCharacter`` if either end splits a stored element. A single element can span
    /// several positions, even at scalar offsets. See <doc:EditingText>.
    public mutating func replace(
        _ range: Range<Int>, with string: String, in text: TextID
    ) throws(AutomergeError) {
        let start = try offset(range.lowerBound)
        // The engine cuts a deletion to the end of the text.
        let count = try count(of: text)
        guard range.upperBound <= count else { throw .indexOutOfRange }
        try edit { try $0.spliceText(obj: text.bytes, start: start, delete: Int64(range.count), chars: string) }
    }

    /// Inserts text at a position.
    public mutating func insert(_ string: String, at index: Int, in text: TextID) throws(AutomergeError) {
        let start = try offset(index)
        try edit { try $0.spliceText(obj: text.bytes, start: start, delete: 0, chars: string) }
    }

    public mutating func append(_ string: String, to text: TextID) throws(AutomergeError) {
        try insert(string, at: count(of: text), in: text)
    }

    public mutating func remove(_ range: Range<Int>, from text: TextID) throws(AutomergeError) {
        try replace(range, with: "", in: text)
    }

    /// Makes the text match a string, changing only the characters that differ.
    ///
    /// When you know what someone typed, ``replace(_:with:in:)-(_,String,_)`` merges better.
    public mutating func update(_ text: TextID, to string: String) throws(AutomergeError) {
        try edit { try $0.updateText(obj: text.bytes, chars: string) }
    }

    /// Makes the text, its marks and its block markers match, changing only what differs.
    ///
    /// In a document opened with ``TextEncoding/utf8``, this throws ``AutomergeError/unexpected(_:)`` and changes nothing
    /// if the text has block markers or `spans` does, because Automerge would edit the wrong positions. Reopen the document
    /// with another encoding to make the update.
    ///
    /// - Parameters:
    ///   - text: The text object to edit.
    ///   - spans: The desired runs of text, marks and block markers in order.
    ///   - expand: Whether new marks grow to cover text inserted at their edges.
    ///   - expandByMark: The same for marks with these names, instead of `expand`.
    public mutating func update(
        _ text: TextID, to spans: [Span],
        expand: MarkExpansion = .after, expandByMark: [String: MarkExpansion] = [:]
    ) throws(AutomergeError) {
        let spans = try engine { try spans.map { try $0.toFfi() } }
        try requireNoBlocksInUTF8(text, spans)
        try edit {
            try $0.updateSpans(
                obj: text.bytes, spans: spans, defaultExpand: expand.ffi, perMarkExpands: expandByMark.mapValues(\.ffi)
            )
        }
    }

    /// Refuses an update that the core would get wrong. It counts a block marker as one position, but one takes up three
    /// in UTF-8. Remove this once core has the fix: https://github.com/automerge/automerge/issues/1842
    private func requireNoBlocksInUTF8(_ text: TextID, _ spans: [AutomergeUniffi.Span]) throws(AutomergeError) {
        guard textEncoding == .utf8 else { return }
        let current = try engine { try document.core.spans(obj: text.bytes) }
        let hasBlock = (current + spans).contains { if case .block = $0 { true } else { false } }
        guard !hasBlock else {
            throw .unexpected(
                "Automerge can't update spans in UTF-8 text with block markers. Use another text encoding. "
                    + "See https://github.com/automerge/automerge/issues/1842")
        }
    }

    /// Puts a named value on a range of text, replacing that name's value there.
    public mutating func mark(
        _ range: Range<Int>, name: String, value: ScalarValue,
        expand: MarkExpansion = .after, in text: TextID
    ) throws(AutomergeError) {
        let (start, end) = try (offset(range.lowerBound), offset(range.upperBound))
        let value = try value.toFfi()
        try edit {
            try $0.mark(obj: text.bytes, start: start, end: end, expand: expand.ffi, name: name, value: value)
        }
    }

    /// Removes a mark from a range of text.
    public mutating func unmark(
        _ range: Range<Int>, name: String, expand: MarkExpansion = .none, in text: TextID
    ) throws(AutomergeError) {
        let (start, end) = try (offset(range.lowerBound), offset(range.upperBound))
        try edit { try $0.unmark(obj: text.bytes, start: start, end: end, expand: expand.ffi, name: name) }
    }

    /// Inserts a block marker, such as the start of a paragraph. It counts as one character, which takes up three
    /// positions in UTF-8.
    @discardableResult
    public mutating func insertBlock(
        _ fields: [String: AutomergeValue] = [:], at index: Int, in text: TextID
    ) throws(AutomergeError) -> MapID {
        let (fields, index) = try (ffiFields(fields), offset(index))
        return try MapID(bytes: edit { try $0.splitBlockWithValue(obj: text.bytes, index: index, block: fields) })
    }

    /// Replaces the block marker at a position.
    @discardableResult
    public mutating func replaceBlock(
        at index: Int, with fields: [String: AutomergeValue], in text: TextID
    ) throws(AutomergeError) -> MapID {
        let (fields, index) = try (ffiFields(fields), offset(index))
        return try MapID(bytes: edit { try $0.updateBlock(obj: text.bytes, index: index, block: fields) })
    }

    /// Removes the block marker at a position, joining its text to the block before it.
    public mutating func removeBlock(at index: Int, from text: TextID) throws(AutomergeError) {
        let index = try offset(index)
        try edit { try $0.joinBlock(obj: text.bytes, index: index) }
    }
}

/// The seconds since 1970 to store as a change's time. Automerge stores 0 for a change without a date, and a date that
/// doesn't fit is left out too.
func changeTime(_ date: Date?) -> Int64 {
    date.flatMap { Int64(exactly: $0.timeIntervalSince1970.rounded(.towardZero)) } ?? 0
}

func changeDate(_ time: Int64) -> Date? {
    time == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(time))
}
