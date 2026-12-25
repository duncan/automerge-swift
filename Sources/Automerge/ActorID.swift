import AutomergeUniffi
import Foundation

/// Identifies one copy of a document, which makes its changes one after another.
///
/// Every new, loaded or forked document gets its own actor. Two copies must never make changes with the same actor, so
/// let the document choose unless you have a way to guarantee that.
public struct ActorID: Equatable, Hashable, Sendable {
    /// The bytes of the actor ID.
    public let data: Data

    init(ffi: AutomergeUniffi.ActorId) {
        data = Data(ffi)
    }

    /// Creates a random actor ID.
    public init() {
        self.init(uuid: UUID())
    }

    /// Creates an actor ID from the contents of a UUID you provide.
    public init(uuid: UUID) {
        data = withUnsafeBytes(of: uuid.uuid) { Data($0) }
    }

    /// Creates an actor ID from the data you provide.
    /// - Parameter data: A maximum of 128 bytes that represents the actor ID.
    ///
    /// Two copies of a document must never make changes with the same actor.
    public init?(data: Data) {
        guard data.count <= 128 else {
            return nil
        }
        self.data = data
    }
}

extension ActorID: CustomStringConvertible {
    /// A hex-encoded string that represents the bytes of the actor ID.
    public var description: String {
        data.map { String(format: "%02hhX", $0) }.joined()
    }
}
