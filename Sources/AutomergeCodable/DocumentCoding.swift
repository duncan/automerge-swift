import Automerge
import Foundation

/// Which values encoding may replace with a value of another type.
///
/// In a list, an element whose type can't change is removed instead, and the new one inserted.
public enum TypeChanges: Hashable, Sendable {
    /// None, apart from null.
    case none
    /// A scalar can replace a scalar of another type, such as a string for a number.
    case scalars
    /// Anything can replace anything. Replacing a map, list or text discards it, and other people's edits to it.
    case all
}

/// Encoding met a value of a type that it wasn't allowed to replace.
public struct TypeChangeError: Error, Hashable, Sendable {
    /// Where the value is, from the object that was encoded into.
    public let path: [String]

    public init(path: [String]) { self.path = path }
}

extension DocumentReader where Self: ~Copyable {
    /// Decodes a map, which is the whole document unless you name another.
    public func decode<T: Decodable>(_ type: T.Type = T.self, from map: MapID = .root) throws -> T {
        try AutomergeValue.map(contents(of: map)).decode(type)
    }

    /// Decodes the value for a key. A missing key decodes as null.
    public func decode<T: Decodable>(
        _ type: T.Type = T.self, from key: String, in map: MapID = .root
    ) throws -> T {
        try (self[key, in: map].map { try contents(of: $0) } ?? .null).decode(type)
    }

    /// Decodes an element of a list.
    public func decode<T: Decodable>(_ type: T.Type = T.self, at index: Int, in list: ListID) throws -> T {
        guard let value = try self[index, in: list] else { throw AutomergeError.indexOutOfRange }
        return try contents(of: value).decode(type)
    }
}

extension Transaction {
    /// Makes a map match a value, with as few edits as it can. The map is the whole document unless you name another.
    ///
    /// Keys that the value doesn't have are removed. In lists, elements are matched by their `id` field if they have
    /// one, and otherwise by their whole value. If encoding throws, the transaction stays as it was.
    ///
    /// The value replaces what's there now. If the document could have changed since you decoded the value, use
    /// ``Automerge/Document/encode(_:changedFrom:to:message:at:typeChanges:)`` instead.
    public mutating func encode<T: Encodable>(
        _ value: T, to map: MapID = .root, typeChanges: TypeChanges = .scalars
    ) throws {
        guard case let .map(fields) = try AutomergeValue(encoding: value) else {
            throw EncodingError.invalidValue(value, .init(
                codingPath: [], debugDescription: "Only a value that encodes as a map can be stored as one."
            ))
        }
        try attempt { edit in
            var encoding = Path(typeChanges: typeChanges)
            try edit.match(map, fields, &encoding)
        }
    }

    /// Makes the value for a key match a value, with as few edits as it can.
    public mutating func encode<T: Encodable>(
        _ value: T, to key: String, in map: MapID = .root, typeChanges: TypeChanges = .scalars
    ) throws {
        let value = try AutomergeValue(encoding: value)
        try attempt { edit in
            var encoding = Path(typeChanges: typeChanges)
            try edit.match(.key(key, map), value, &encoding)
        }
    }

    /// Makes an element of a list match a value, with as few edits as it can.
    public mutating func encode<T: Encodable>(
        _ value: T, at index: Int, in list: ListID, typeChanges: TypeChanges = .scalars
    ) throws {
        let value = try AutomergeValue(encoding: value)
        guard try self[index, in: list] != nil else { throw AutomergeError.indexOutOfRange }
        try attempt { edit in
            var encoding = Path(typeChanges: typeChanges)
            try edit.match(.index(index, list), value, &encoding)
        }
    }
}

extension Document {
    /// Encodes a value that you decoded from an earlier version, and keeps what others have changed since.
    ///
    /// ```swift
    /// let heads = document.heads
    /// var trip = try document.snapshot.decode(Trip.self)
    /// // Later, after the person has edited it and other changes have arrived:
    /// try document.encode(trip, changedFrom: heads)
    /// ```
    ///
    /// Your changes are the differences between the value and that version. If the document has moved on, they're made
    /// in a fork of that version, by a new actor, and merged.
    @discardableResult
    public func encode<T: Encodable>(
        _ value: T, changedFrom heads: Heads, to map: MapID = .root,
        message: String? = nil, at date: Date = Date(), typeChanges: TypeChanges = .scalars
    ) throws -> DocumentChange {
        if heads == self.heads {
            return try change(message: message, at: date) {
                try $0.encode(value, to: map, typeChanges: typeChanges)
            }.change
        }
        let fork = try snapshot(at: heads).fork()
        try fork.change(message: message, at: date) { try $0.encode(value, to: map, typeChanges: typeChanges) }
        return try merge(fork.snapshot, origin: .local)
    }
}

// MARK: - Matching

private struct Path {
    let typeChanges: TypeChanges
    var keys: [String] = []

    mutating func at(_ key: String, _ body: (inout Path) throws -> Void) rethrows {
        keys.append(key)
        try body(&self)
        keys.removeLast()
    }
}

private enum Place {
    case key(String, MapID)
    case index(Int, ListID)

    var name: String {
        switch self {
        case let .key(key, _): key
        case let .index(index, _): String(index)
        }
    }
}

/// What makes a list element the same one in two versions.
private enum Identity: Hashable {
    case id(ScalarValue)
    case value(AutomergeValue)

    init(_ value: AutomergeValue) {
        if case let .map(fields) = value, case let .scalar(id)? = fields["id"], id != .null {
            self = .id(id)
        } else {
            self = .value(value)
        }
    }

    var isID: Bool { if case .id = self { true } else { false } }
}

extension Transaction {
    private mutating func match(_ map: MapID, _ fields: [String: AutomergeValue], _ path: inout Path) throws {
        for key in try keys(in: map) where fields[key] == nil { try remove(key, from: map) }
        // In order, so that the same value always makes the same edits.
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) { try match(.key(key, map), value, &path) }
    }

    private mutating func match(_ place: Place, _ new: AutomergeValue, _ path: inout Path) throws {
        let old = switch place {
        case let .key(key, map): try self[key, in: map]
        case let .index(index, list): try self[index, in: list]
        }
        try path.at(place.name) { path in
            switch (old, new) {
            case let (.map(id), .map(fields)): try match(id, fields, &path)
            case let (.list(id), .list(values)): try match(id, values, &path)
            case let (.text(id), .text(string)):
                if try self.string(of: id) != string { try update(id, to: string) }
            case let (.scalar(.counter(old)), .scalar(.counter(new))):
                guard new != old else { return }
                let (amount, overflow) = new.subtractingReportingOverflow(old)
                switch place {
                // Another device can have put the counter too far away to reach by adding.
                case let .key(key, map) where overflow: try set(key, to: .counter(new), in: map)
                case let .index(index, list) where overflow: try set(index, to: .counter(new), in: list)
                case let .key(key, map): try increment(key, by: amount, in: map)
                case let .index(index, list): try increment(at: index, by: amount, in: list)
                }
            case let (.scalar(old), .scalar(new)) where old == new: break
            default:
                guard path.typeChanges.allow(old.map(Kind.init), Kind(new)) else { throw TypeChangeError(path: path.keys) }
                switch place {
                case let .key(key, map): try set(key, to: new, in: map)
                case let .index(index, list): try set(index, to: new, in: list)
                }
            }
        }
    }

    private mutating func match(_ list: ListID, _ new: [AutomergeValue], _ path: inout Path) throws {
        let old = try contents(of: list)
        let (before, after) = (old.map(Identity.init), new.map(Identity.init))
        var (index, from, to) = (0, 0, 0)
        for (nextFrom, nextTo) in commonElements(before, after) + [(old.count, new.count)] {
            // Between elements that stayed, change values in place, then remove or insert the rest.
            while from < nextFrom, to < nextTo, !before[from].isID, !after[to].isID {
                if path.typeChanges.allow(Kind(old[from]), Kind(new[to])) {
                    try match(.index(index, list), new[to], &path)
                } else {
                    try remove(at: index, from: list)
                    try insert(new[to], at: index, in: list)
                }
                (index, from, to) = (index + 1, from + 1, to + 1)
            }
            while from < nextFrom {
                try remove(at: index, from: list)
                from += 1
            }
            while to < nextTo {
                try insert(new[to], at: index, in: list)
                (index, to) = (index + 1, to + 1)
            }
            if from < old.count, to < new.count {
                if old[from] != new[to] { try match(.index(index, list), new[to], &path) }
                (index, from, to) = (index + 1, from + 1, to + 1)
            }
        }
    }
}

/// The positions of elements that are in both lists, in the same order.
private func commonElements(_ old: [Identity], _ new: [Identity]) -> [(Int, Int)] {
    let start = zip(old, new).prefix { $0 == $1 }.count
    let end = zip(old[start...].reversed(), new[start...].reversed()).prefix { $0 == $1 }.count
    let (oldMiddle, newMiddle) = (start ..< old.count - end, start ..< new.count - end)

    let middle: [(Int, Int)]
    // The full comparison can take time proportional to the product of the lengths.
    if oldMiddle.count * newMiddle.count <= 4_000_000 {
        var (removed, inserted) = (Set<Int>(), Set<Int>())
        for change in new[newMiddle].difference(from: old[oldMiddle]) {
            switch change {
            case let .remove(offset, _, _): removed.insert(start + offset)
            case let .insert(offset, _, _): inserted.insert(start + offset)
            }
        }
        middle = Array(zip(
            oldMiddle.filter { !removed.contains($0) }, newMiddle.filter { !inserted.contains($0) }
        ))
    } else {
        middle = commonUniqueElements(old, oldMiddle, new, newMiddle)
    }
    return (0 ..< start).map { ($0, $0) } + middle
        + (0 ..< end).map { (old.count - end + $0, new.count - end + $0) }
}

/// The longest run, in order, of elements that are in each range exactly once. Elements with an ID always are, unless
/// two have the same one.
private func commonUniqueElements(
    _ old: [Identity], _ oldRange: Range<Int>, _ new: [Identity], _ newRange: Range<Int>
) -> [(Int, Int)] {
    func unique(_ elements: [Identity], _ range: Range<Int>) -> [Identity: Int] {
        Dictionary(range.map { (elements[$0], $0) }) { _, _ in -1 }.filter { $0.value >= 0 }
    }
    let (oldPositions, newPositions) = (unique(old, oldRange), unique(new, newRange))
    let pairs = oldRange.compactMap { from -> (Int, Int)? in
        guard oldPositions[old[from]] == from, let to = newPositions[old[from]] else { return nil }
        return (from, to)
    }
    // The longest increasing subsequence of the new positions. `ends[n]` is the pair that ends the best run of n + 1.
    var (ends, previous) = ([Int](), [Int?](repeating: nil, count: pairs.count))
    for (index, pair) in pairs.enumerated() {
        var (low, high) = (0, ends.count)
        while low < high {
            let middle = (low + high) / 2
            if pairs[ends[middle]].1 < pair.1 { low = middle + 1 } else { high = middle }
        }
        previous[index] = low > 0 ? ends[low - 1] : nil
        if low == ends.count { ends.append(index) } else { ends[low] = index }
    }
    var (result, next) = ([(Int, Int)](), ends.last)
    while let index = next {
        result.append(pairs[index])
        next = previous[index]
    }
    return result.reversed()
}

private enum Kind: Equatable {
    case map, list, text
    case scalar(ScalarValue)

    init(_ value: Value) {
        switch value {
        case .map: self = .map
        case .list: self = .list
        case .text: self = .text
        case let .scalar(value): self = .scalar(value)
        }
    }

    init(_ value: AutomergeValue) {
        switch value {
        case .map: self = .map
        case .list: self = .list
        case .text: self = .text
        case let .scalar(value): self = .scalar(value)
        }
    }
}

extension TypeChanges {
    fileprivate func allow(_ old: Kind?, _ new: Kind) -> Bool {
        guard let old, old != .scalar(.null), new != .scalar(.null), old != new else { return true }
        switch (old, new, self) {
        case (_, _, .all), (.scalar, .scalar, .scalars): return true
        case let (.scalar(old), .scalar(new), .none): return old.hasSameType(as: new)
        default: return false
        }
    }
}

extension ScalarValue {
    fileprivate func hasSameType(as other: ScalarValue) -> Bool {
        switch (self, other) {
        case (.bytes, .bytes), (.string, .string), (.uint, .uint), (.int, .int), (.double, .double),
             (.counter, .counter), (.timestamp, .timestamp), (.bool, .bool), (.unknown, .unknown), (.null, .null): true
        default: false
        }
    }
}
