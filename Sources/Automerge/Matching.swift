// Makes part of a document match a value while keeping what other people change at the same time. `update(_:to:)` and the
// AutomergeCodable module both use it.

/// Which values matching may replace with a value of another type.
package enum Replacements {
    case sameType, scalars, anything
}

/// Matching met a value of a type that it wasn't allowed to replace.
package struct ReplacementError: Error {
    /// Where the value is, from the object that was matched.
    package let path: [String]
}

private struct Path {
    let allowed: Replacements
    var keys: [String] = []

    mutating func at(_ key: String, _ body: (inout Path) throws -> Void) rethrows {
        keys.append(key)
        try body(&self)
        keys.removeLast()
    }
}

/// A key or a position that holds a value.
package enum Place {
    case key(String, MapID)
    case index(Int, ListID)

    fileprivate var name: String {
        switch self {
        case let .key(key, _): key
        case let .index(index, _): String(index)
        }
    }
}

/// What makes a list element the same one in two versions.
private enum Identity: Hashable {
    case id(ScalarValue)
    /// A string ID, byte by byte. Two that are only equal in Swift belong to different records.
    case stringID([UInt8])
    case value(AutomergeValue)

    init(_ value: AutomergeValue) {
        if case let .map(fields) = value, case let .scalar(id)? = fields["id"], id != .null {
            self = if case let .string(id) = id { .stringID(Array(id.utf8)) } else { .id(id) }
        } else {
            self = .value(value)
        }
    }

    var isID: Bool { if case .value = self { false } else { true } }
}

extension Transaction {
    /// Makes a map match, with as few edits as it can. If this throws, some of them can have been made.
    package mutating func match(_ map: MapID, _ fields: [String: AutomergeValue], allowing: Replacements) throws {
        var path = Path(allowed: allowing)
        try match(map, fields, &path)
    }

    package mutating func match(_ list: ListID, _ values: [AutomergeValue], allowing: Replacements) throws {
        var path = Path(allowed: allowing)
        try match(list, values, &path)
    }

    package mutating func match(_ place: Place, _ value: AutomergeValue, allowing: Replacements) throws {
        var path = Path(allowed: allowing)
        try match(place, value, &path)
    }

    private mutating func match(_ map: MapID, _ fields: [String: AutomergeValue], _ path: inout Path) throws {
        // Automerge compares keys byte by byte. A key that's only equal in Swift would stay beside the new one.
        let names = Set(fields.keys.map { Array($0.utf8) })
        for key in try keys(in: map) where !names.contains(Array(key.utf8)) { try remove(key, from: map) }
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
                if try !self.string(of: id).isIdentical(to: string) { try update(id, to: string) }
            case let (.scalar(.counter(old)), .scalar(.counter(new))):
                guard new != old else { return }
                let (amount, overflow) = new.subtractingReportingOverflow(old)
                switch place {
                // Another device can have put the counter too far away to reach by adding.
                case let .key(key, map) where overflow: try set(key, to: .counter(new), in: map)
                case let .index(index, list) where overflow: try set(at: index, to: .counter(new), in: list)
                case let .key(key, map): try increment(key, by: amount, in: map)
                case let .index(index, list): try increment(at: index, by: amount, in: list)
                }
            case let (.scalar(old), .scalar(new)) where old.isIdentical(to: new): break
            default:
                guard path.allowed.allow(old.map(Kind.init), Kind(new)) else { throw ReplacementError(path: path.keys) }
                switch place {
                case let .key(key, map): try set(key, to: new, in: map)
                case let .index(index, list): try set(at: index, to: new, in: list)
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
                if path.allowed.allow(Kind(old[from]), Kind(new[to])) {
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
                if !old[from].isIdentical(to: new[to]) { try match(.index(index, list), new[to], &path) }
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

// Swift strings are equal if they look the same, but they can have different scalars, which these tell apart.

extension String {
    fileprivate func isIdentical(to other: String) -> Bool { utf8.elementsEqual(other.utf8) }
}

extension ScalarValue {
    fileprivate func isIdentical(to other: ScalarValue) -> Bool {
        if case let (.string(old), .string(new)) = (self, other) { old.isIdentical(to: new) } else { self == other }
    }
}

extension AutomergeValue {
    fileprivate func isIdentical(to other: AutomergeValue) -> Bool {
        switch (self, other) {
        case let (.scalar(old), .scalar(new)): old.isIdentical(to: new)
        case let (.text(old), .text(new)): old.isIdentical(to: new)
        case let (.list(old), .list(new)):
            old.count == new.count && zip(old, new).allSatisfy { $0.isIdentical(to: $1) }
        case let (.map(old), .map(new)):
            old.count == new.count && old.allSatisfy { key, value in
                guard let index = new.index(forKey: key) else { return false }
                return new[index].key.isIdentical(to: key) && value.isIdentical(to: new[index].value)
            }
        default: false
        }
    }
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

extension Replacements {
    fileprivate func allow(_ old: Kind?, _ new: Kind) -> Bool {
        guard let old, old != .scalar(.null), new != .scalar(.null), old != new else { return true }
        switch (old, new, self) {
        case (_, _, .anything), (.scalar, .scalar, .scalars): return true
        case let (.scalar(old), .scalar(new), .sameType): return old.hasSameType(as: new)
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
