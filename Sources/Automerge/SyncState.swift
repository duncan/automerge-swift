import class AutomergeUniffi.SyncState
import Foundation

typealias FfiSyncState = AutomergeUniffi.SyncState

/// The state of a synchronisation session with another peer.
///
/// Use ``encode()`` to generate a byte representation of the SyncState to persist it, and use ``init(bytes:)`` to
/// initialize a new instance from those bytes.
///
/// The sync protocol is designed to run over a reliable in-order transport with
/// the ``SyncState`` tracking the state between successive calls to
/// ``Document/syncMessage(for:)`` and
/// ``Document/receiveSyncMessage(_:from:)``.
///
/// For an example, see <doc:Sync>.
///
/// Each document needs its own state for each peer. This is a class because sending and receiving messages change it.
public final class SyncState: Sendable {
    // The engine's state has its own lock.
    let ffi_state: FfiSyncState

    /// The heads last reported by a peer.
    ///
    /// Use ``Document/receiveSyncMessage(_:from:)`` to update a sync state, which updates this value.
    public var theirHeads: Heads? {
        ffi_state.theirHeads().map(Heads.init(ffi:))
    }

    /// Whether this side ignores the peer's changes.
    ///
    /// A read-only side still sends its own changes. It tells the peer that it's read-only, so the peer doesn't send
    /// any. Setting this back to `false` starts syncing again from the beginning, and asks the peer to send what this
    /// side ignored.
    ///
    /// ``encode()`` doesn't save this, so set it again on a state you create from data.
    public var isReadOnly: Bool {
        get { ffi_state.readOnly() }
        set { ffi_state.setReadOnly(readOnly: newValue) }
    }

    /// Whether the peer's last message said that it ignores this side's changes.
    public var isPeerReadOnly: Bool {
        ffi_state.peerReadOnly()
    }

    /// Create a new, empty sync state.
    public init() {
        ffi_state = FfiSyncState()
    }

    /// Creates a new, empty sync state that can ignore the peer's changes.
    /// - Parameter readOnly: Whether to ignore the peer's changes while sending this side's. See ``isReadOnly``.
    public convenience init(readOnly: Bool) {
        self.init()
        isReadOnly = readOnly
    }

    /// Create a sync state from data.
    /// - Parameter bytes: The data that represents a serialized sync state.
    ///
    /// Serialize a sync state using ``SyncState/encode()``.
    public init(bytes: Data) throws(AutomergeError) {
        ffi_state = try engine { try FfiSyncState.decode(bytes: Array(bytes)) }
    }

    /// Reset the state if the connection is interrupted
    ///
    /// Some of the state in a ``SyncState`` relies on the reliable, in-order
    /// nature of the transport. If a connection has dropped and this can no
    /// longer be relied (messages may have been lost, or may be redelivered
    /// etc. etc.) then you must call ``reset()`` before continuing to synch.
    ///
    /// This keeps ``isReadOnly`` as it is.
    public func reset() {
        ffi_state.reset()
    }

    /// Serialize this sync state
    ///
    /// The serialized representation does not include session data which
    /// depends on reliable in-order delivery. That is, you don't need to call
    /// ``reset()`` on a decoded sync state.
    public func encode() -> Data {
        Data(ffi_state.encode())
    }
}
