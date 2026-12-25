import enum AutomergeUniffi.TextEncoding
import Foundation

/// The units that positions and ranges in text count. See <doc:EditingText>.
///
/// Choose the same encoding when reopening a document. The file doesn’t record this setting.
public enum TextEncoding: Hashable, Sendable {
    /// Counts grapheme clusters when writing text. A cluster such as 👍🏽 can contain several scalars.
    /// Existing elements retain their boundaries when you open a document from another writer.
    case graphemeCluster

    /// Counts Unicode scalars, as in `string.unicodeScalars.count`. This is the default.
    case unicodeScalar

    /// Counts bytes, as in `string.utf8.count`.
    case utf8

    /// Counts UTF-16 code units, as in `string.utf16.count` and `NSString.length`.
    case utf16
}

// MARK: - Adapters
typealias FfiTextEncoding = AutomergeUniffi.TextEncoding

extension FfiTextEncoding {
    var textEncoding: TextEncoding {
        switch self {
        case .graphemeCluster: return .graphemeCluster
        case .unicodeCodePoint: return .unicodeScalar
        case .utf16CodeUnit: return .utf16
        case .utf8CodeUnit: return .utf8
        }
    }
}

extension TextEncoding {
    var ffi_textEncoding: FfiTextEncoding {
        switch self {
        case .graphemeCluster: return .graphemeCluster
        case .unicodeScalar: return .unicodeCodePoint
        case .utf16: return .utf16CodeUnit
        case .utf8: return .utf8CodeUnit
        }
    }
}
