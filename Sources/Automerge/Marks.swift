import enum AutomergeUniffi.ExpandMark
import struct AutomergeUniffi.Mark

/// A named value on a range of text, such as bold or a link.
public struct Mark: Hashable, Sendable {
    public let range: Range<Int>
    public let name: String
    public let value: ScalarValue

    public init(_ range: Range<Int>, name: String, value: ScalarValue) {
        self.range = range
        self.name = name
        self.value = value
    }

    init(ffi: AutomergeUniffi.Mark) {
        // The engine can report a mark that ends before it starts once all of its text is gone.
        self.init(Int(ffi.start) ..< Int(max(ffi.start, ffi.end)), name: ffi.name, value: .fromFfi(value: ffi.value))
    }
}

/// Whether a mark grows to cover text inserted at its edges.
public enum MarkExpansion: Hashable, Sendable {
    /// Text inserted just before the mark joins it.
    case before
    /// Text inserted just after the mark joins it.
    case after
    case both
    case none

    var ffi: AutomergeUniffi.ExpandMark {
        switch self {
        case .before: .before
        case .after: .after
        case .both: .both
        case .none: .none
        }
    }
}
