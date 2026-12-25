import Foundation

/// A version of a document: the hashes of its latest changes.
///
/// Two copies of a document with equal heads have the same changes. After copies change apart and merge, a version can
/// have more than one hash.
public struct Heads: Hashable, Sendable {
    public let hashes: Set<ChangeHash>

    public init(_ hashes: some Sequence<ChangeHash>) {
        self.hashes = Set(hashes)
    }

    /// The version of a document that has no changes.
    public static let empty = Heads([])

    public var isEmpty: Bool { hashes.isEmpty }

    var ffi: [[UInt8]] { hashes.map(\.bytes) }

    init(ffi: [[UInt8]]) {
        self.init(ffi.map(ChangeHash.init(bytes:)))
    }
}

extension Heads {
    /// The hashes as bytes, in an order that depends only on the hashes. Equal heads have equal data.
    public var data: Data {
        // Existing files hold this order, so keep it.
        Data(hashes.map(\.bytes).sorted { $1.lexicographicallyPrecedes($0) }.joined())
    }

    /// Reads what ``data`` wrote. Returns `nil` if the data isn't a whole number of hashes.
    public init?(data: Data) {
        guard data.count.isMultiple(of: 32) else { return nil }
        let bytes = [UInt8](data)
        self.init(stride(from: 0, to: bytes.count, by: 32).map { ChangeHash(bytes: Array(bytes[$0 ..< $0 + 32])) })
    }
}

extension Heads: Codable {
    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode([ChangeHash].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hashes.sorted { $0.description < $1.description })
    }
}

extension Heads: CustomStringConvertible {
    public var description: String {
        "[" + hashes.map { String($0.description.prefix(8)) }.sorted().joined(separator: ", ") + "]"
    }
}
