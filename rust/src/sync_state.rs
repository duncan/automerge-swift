use std::sync::RwLock;

use automerge as am;

use crate::ChangeHash;

#[derive(Debug, thiserror::Error)]
pub enum DecodeSyncStateError {
    #[error(transparent)]
    Internal(#[from] am::sync::DecodeStateError),
}

pub struct SyncState(pub(crate) RwLock<am::sync::State>);

impl SyncState {
    pub fn new() -> Self {
        Self(RwLock::new(am::sync::State::new()))
    }

    pub fn decode(bytes: Vec<u8>) -> Result<Self, DecodeSyncStateError> {
        Ok(SyncState(RwLock::new(am::sync::State::decode(
            bytes.as_slice(),
        )?)))
    }

    pub fn encode(&self) -> Vec<u8> {
        crate::lock::read(&self.0).encode()
    }

    pub fn reset(&self) {
        let mut s = crate::lock::write(&self.0);
        let encoded = s.encode();
        // Can't fail: this decodes what the line above just encoded.
        let mut decoded = am::sync::State::decode(encoded.as_slice()).unwrap();
        // The encoding leaves out this side's choice.
        decoded.read_only = s.read_only;
        *s = decoded
    }

    pub fn read_only(&self) -> bool {
        crate::lock::read(&self.0).read_only
    }

    pub fn set_read_only(&self, read_only: bool) {
        crate::lock::write(&self.0).set_read_only(read_only)
    }

    pub fn peer_read_only(&self) -> bool {
        crate::lock::read(&self.0).is_peer_read_only()
    }

    pub fn their_heads(&self) -> Option<Vec<ChangeHash>> {
        let sync = crate::lock::read(&self.0);
        sync.their_heads
            .as_ref()
            .map(|heads| heads.iter().map(ChangeHash::from).collect())
    }
}

impl Default for SyncState {
    fn default() -> Self {
        Self::new()
    }
}
