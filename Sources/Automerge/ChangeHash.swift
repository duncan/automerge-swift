import AutomergeUniffi
import Foundation

/// An opaque hash that represents a change within an Automerge document.
///
/// To save a hash or send it to someone else, use its ``description``, or encode it with `Codable`. Automerge's Rust
/// and JavaScript libraries write the same text:
///
/// ```swift
/// let saved = hash.description
/// let restored = ChangeHash(saved)
/// ```
public struct ChangeHash: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    var bytes: [UInt8]

    /// The hex value of the change hash.
    public var debugDescription: String {
        bytes.map { hex($0) }.joined()
    }
}

extension ChangeHash: LosslessStringConvertible {
    /// The hash as 64 lowercase hexadecimal digits.
    public var description: String {
        debugDescription
    }

    /// Creates a change hash from its ``description``.
    ///
    /// - Returns: `nil` if the text isn't 64 hexadecimal digits. A well-formed hash can still belong to a change that a
    ///   document doesn't have.
    public init?(_ description: String) {
        let digits = description.utf8.compactMap { digit -> UInt8? in
            switch digit {
            case UInt8(ascii: "0") ... UInt8(ascii: "9"): return digit - UInt8(ascii: "0")
            case UInt8(ascii: "a") ... UInt8(ascii: "f"): return digit - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A") ... UInt8(ascii: "F"): return digit - UInt8(ascii: "A") + 10
            default: return nil
            }
        }
        guard digits.count == 64, description.utf8.count == 64 else { return nil }
        self.init(bytes: stride(from: 0, to: 64, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
}

extension ChangeHash: Codable {
    /// Decodes a change hash from its ``description``.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let hash = try ChangeHash(container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "The text isn't a change hash")
        }
        self = hash
    }

    /// Encodes the change hash as its ``description``.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Two lowercase hexadecimal digits.
func hex(_ byte: UInt8) -> String {
    (byte < 16 ? "0" : "") + String(byte, radix: 16)
}
