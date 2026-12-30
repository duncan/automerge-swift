import Automerge
import Foundation

/// SplitMix64: a small, fast generator whose sequence depends only on its seed, so a failing seed
/// reproduces exactly on any platform. The bounded helpers below avoid the standard library's
/// `random(in:using:)`, whose algorithm isn't guaranteed to stay the same between Swift versions.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A value in `0 ..< count`. The modulo bias is irrelevant for counts this small.
    mutating func below(_ count: Int) -> Int {
        precondition(count > 0)
        return Int(next() % UInt64(count))
    }

    /// True `percent` percent of the time.
    mutating func chance(_ percent: Int) -> Bool {
        below(100) < percent
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[below(values.count)]
    }

    mutating func shuffle<T>(_ values: [T]) -> [T] {
        var values = values
        guard values.count > 1 else { return values }
        for index in stride(from: values.count - 1, to: 0, by: -1) {
            values.swapAt(index, below(index + 1))
        }
        return values
    }
}

/// Makes random, valid edits to documents: sets, inserts, removals, increments, replacements and marks,
/// on maps, lists and text anywhere in the document. Keys are drawn from a small pool so that
/// replicas editing concurrently often touch the same keys and elements.
struct RandomEditor {
    var random: SeededGenerator
    /// A description of every edit made so far, for reproducing a failure.
    var log: [String] = []

    /// Objects beyond this many aren't created, which keeps documents small enough to check quickly.
    let maxObjects = 12

    init(seed: UInt64) {
        random = SeededGenerator(seed: seed)
    }

    static let keys = ["a", "b", "c", "d", "e"]
    static let strings = ["", "x", "hello", "🇬🇧", "👨‍👨‍👧‍👦", "e\u{301}", "line\nbreak"]
    static let markNames = ["bold", "link", "comment"]

    /// The kinds of object an edit can create.
    private enum ObjectKind { case map, list, text }

    mutating func edit(_ doc: inout Transaction, as name: String) throws {
        let objects = try Self.objects(in: doc)
        let canCreate = objects.count < maxObjects
        switch random.pick(objects) {
        case let .map(map): try editMap(map, in: &doc, as: name, canCreate: canCreate)
        case let .list(list): try editList(list, in: &doc, as: name, canCreate: canCreate)
        case let .text(text): try editText(text, in: &doc, as: name)
        case .scalar: break
        }
    }

    private mutating func editMap(
        _ map: MapID, in doc: inout Transaction, as name: String, canCreate: Bool
    ) throws {
        let key = random.pick(Self.keys)
        let existing = try doc[key, in: map]
        switch random.below(10) {
        case 0 ..< 4:
            let value = randomScalar()
            log.append("\(name): set \(map)[\(key)] = \(value)")
            try doc.set(key, to: .scalar(value), in: map)
        case 4 ..< 6 where canCreate:
            let kind = randomObjectKind()
            log.append("\(name): make \(map)[\(key)] = \(kind)")
            switch kind {
            case .map: _ = try doc.makeMap(key, in: map)
            case .list: _ = try doc.makeList(key, in: map)
            case .text: _ = try doc.makeText(key, in: map)
            }
        case 6 ..< 8 where existing != nil:
            log.append("\(name): remove \(map)[\(key)]")
            try doc.remove(key, from: map)
        default:
            if case .scalar(.counter) = existing {
                let amount = Int64(random.below(21)) - 10
                log.append("\(name): increment \(map)[\(key)] by \(amount)")
                try doc.increment(key, by: amount, in: map)
            } else {
                log.append("\(name): set \(map)[\(key)] = counter 0")
                try doc.set(key, to: .counter(0), in: map)
            }
        }
    }

    private mutating func editList(
        _ list: ListID, in doc: inout Transaction, as name: String, canCreate: Bool
    ) throws {
        let length = try doc.count(of: list)
        let index = random.below(length + 1)
        switch random.below(10) {
        case 0 ..< 3:
            let value = randomScalar()
            log.append("\(name): insert \(list)[\(index)] = \(value)")
            try doc.insert(.scalar(value), at: index, in: list)
        case 3 ..< 5 where canCreate:
            let kind = randomObjectKind()
            log.append("\(name): insert \(list)[\(index)] = \(kind)")
            switch kind {
            case .map: _ = try doc.insertMap(at: index, in: list)
            case .list: _ = try doc.insertList(at: index, in: list)
            case .text: _ = try doc.insertText(at: index, in: list)
            }
        case 5 ..< 7 where length > 0:
            let index = random.below(length)
            let value = randomScalar()
            log.append("\(name): set \(list)[\(index)] = \(value)")
            try doc.set(at: index, to: .scalar(value), in: list)
        case 7 where length > 0:
            let index = random.below(length)
            log.append("\(name): remove \(list)[\(index)]")
            try doc.remove(at: index, from: list)
        case 8 where length > 0:
            let index = random.below(length)
            if case .scalar(.counter) = try doc[index, in: list] {
                log.append("\(name): increment \(list)[\(index)] by 1")
                try doc.increment(at: index, in: list)
            } else {
                log.append("\(name): set \(list)[\(index)] = counter 1")
                try doc.set(at: index, to: .counter(1), in: list)
            }
        default:
            let delete = random.below(min(3, length - index) + 1)
            let values = (0 ..< random.below(3)).map { _ in
                canCreate && random.chance(30) ? randomNested() : .scalar(randomScalar())
            }
            log.append("\(name): replace \(list)[\(index)] delete \(delete) insert \(values)")
            try doc.replace(index ..< index + delete, with: values, in: list)
        }
    }

    private mutating func editText(_ text: TextID, in doc: inout Transaction, as name: String) throws {
        let length = try doc.count(of: text)
        switch random.below(10) {
        case 0 ..< 5:
            let start = random.below(length + 1)
            let delete = random.below(min(3, length - start) + 1)
            let value = random.pick(Self.strings)
            log.append("\(name): replace \(text)[\(start)] delete \(delete) insert \(value.debugDescription)")
            try doc.replace(start ..< start + delete, with: value, in: text)
        case 5 ..< 8 where length > 0:
            let start = random.below(length)
            let end = start + 1 + random.below(length - start)
            let markName = random.pick(Self.markNames)
            let expand = random.pick([MarkExpansion.none, .before, .after, .both])
            let value: ScalarValue = random.chance(20) ? .null : random.pick([.bool(true), .string("v")])
            log.append("\(name): mark \(text)[\(start)..<\(end)] \(markName) = \(value) expand \(expand)")
            try doc.mark(start ..< end, name: markName, value: value, expand: expand, in: text)
        default:
            let value = random.pick(Self.strings) + random.pick(Self.strings)
            log.append("\(name): update \(text) = \(value.debugDescription)")
            try doc.update(text, to: value)
        }
    }

    private mutating func randomScalar() -> ScalarValue {
        switch random.below(10) {
        case 0: return .string(random.pick(Self.strings))
        case 1: return .int(random.pick([0, -1, 42, .min, .max]))
        case 2: return .uint(random.pick([0, 7, .max]))
        case 3: return .double(random.pick([0.5, -0.0, .infinity, 1e-300]))
        case 4: return .bool(random.chance(50))
        case 5: return .null
        case 6: return .bytes(Data((0 ..< random.below(4)).map { _ in UInt8(random.below(256)) }))
        case 7: return .timestamp(Date(timeIntervalSince1970: TimeInterval(random.below(2_000_000_000))))
        case 8: return .counter(Int64(random.below(10)))
        default: return .string("s\(random.below(100))")
        }
    }

    /// A small object with scalars, text and another object in it.
    private mutating func randomNested() -> AutomergeValue {
        let scalar = AutomergeValue.scalar(randomScalar())
        switch randomObjectKind() {
        case .map: return .map([random.pick(Self.keys): scalar, "nested": .list([.text(random.pick(Self.strings))])])
        case .list: return .list([scalar, .map([random.pick(Self.keys): .text(random.pick(Self.strings))])])
        case .text: return .text(random.pick(Self.strings))
        }
    }

    private mutating func randomObjectKind() -> ObjectKind {
        random.pick([.map, .list, .text])
    }

    /// Every object in the document, root first, in a deterministic order.
    static func objects(in doc: borrowing Transaction) throws -> [Value] {
        var result: [Value] = [.map(.root)]
        var index = 0
        while index < result.count {
            let children: [Value]
            switch result[index] {
            case let .map(map): children = try doc.entries(in: map).map(\.value)
            case let .list(list): children = try doc.values(in: list)
            case .text, .scalar: children = []
            }
            index += 1
            for child in children {
                if case .scalar = child { continue }
                result.append(child)
            }
        }
        return result
    }
}
