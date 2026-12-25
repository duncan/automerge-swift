import enum AutomergeUniffi.Span

/// A run of text with the same marks, or a block marker.
public enum Span: Hashable, Sendable {
    case text(String, marks: [String: ScalarValue] = [:])
    case block([String: AutomergeValue])

    init(ffi: AutomergeUniffi.Span) throws(AutomergeError) {
        switch ffi {
        case let .text(text, marks): self = .text(text, marks: marks.mapValues { .fromFfi(value: $0) })
        case let .block(value): self = try .block(fields(ffi: value))
        }
    }

    func toFfi() throws(AutomergeError) -> AutomergeUniffi.Span {
        switch self {
        case let .text(text, marks):
            return try .text(text: text, marks: engine { try marks.mapValues { try $0.toFfi() } })
        case let .block(value):
            return try .block(value: ffiFields(value))
        }
    }
}
