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
        bytes.map { String(format: "%02hhx", $0) }.joined()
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

public extension Set<ChangeHash> {
    /// Transforms each `ChangeHash` in the set into its byte array (`[UInt8]`). This raw byte representation
    /// captures the state of the document at a specific point in its history, allowing for efficient storage
    /// and retrieval of document states.
    func raw() -> Data {
        let rawBytes = map(\.bytes).sorted { lhs, rhs in
            lhs.debugDescription > rhs.debugDescription
        }
        return Data(rawBytes.joined())
    }
}

public extension Data {
    /// Interprets the data to return the data as a set of change hashes that represent a state within an Automerge
    /// document. If the data is not a multiple of 32 bytes, returns nil.
    func heads() -> Set<ChangeHash>? {
        let rawBytes: [UInt8] = Array(self)
        guard rawBytes.count % 32 == 0 else { return nil }
        let totalHashes = rawBytes.count / 32
        let heads = (0 ..< totalHashes).map { index in
            let lowerBound = index * 32
            let upperBound = (index + 1) * 32
            let bytes = rawBytes[lowerBound ..< upperBound]
            return ChangeHash(bytes: Array(bytes))
        }
        return Set(heads)
    }
}
