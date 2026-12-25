import struct AutomergeUniffi.MarkValue
import enum AutomergeUniffi.Span

/// A run of text with the same marks, or a block marker.
public enum Span: Hashable, Sendable {
    case text(String, marks: [String: ScalarValue] = [:])
    case block([String: AutomergeValue])

    init(ffi: AutomergeUniffi.Span) throws(AutomergeError) {
        switch ffi {
        case let .text(text, marks): self = try .text(text, marks: marksByName(marks.map { ($0.name, .fromFfi(value: $0.value)) }))
        case let .block(value): self = try .block(fields(ffi: value))
        }
    }

    func toFfi() throws(AutomergeError) -> AutomergeUniffi.Span {
        switch self {
        case let .text(text, marks):
            return try .text(text: text, marks: engine { try marks.map { try MarkValue(name: $0.key, value: $0.value.toFfi()) } })
        case let .block(value):
            return try .block(value: ffiFields(value))
        }
    }
}

/// Two marks can have names that differ in Automerge and are equal in Swift. A dictionary would lose one of them, and
/// writing it back would remove that mark from the text.
func marksByName(_ marks: [(String, ScalarValue)]) throws(AutomergeError) -> [String: ScalarValue] {
    var byName = [String: ScalarValue](minimumCapacity: marks.count)
    for (name, value) in marks {
        guard byName.updateValue(value, forKey: name) == nil else { throw .equivalentKeys(name) }
    }
    return byName
}
