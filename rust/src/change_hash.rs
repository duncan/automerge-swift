use automerge as am;

#[derive(Clone)]
pub struct ChangeHash(Vec<u8>);

impl From<ChangeHash> for am::ChangeHash {
    fn from(value: ChangeHash) -> Self {
        // Can't fail: Swift creates a ChangeHash only from one that this library converted, or from
        // text or data that it has checked holds 32 bytes.
        let inner: [u8; 32] = value.0.try_into().unwrap();
        am::ChangeHash(inner)
    }
}

impl From<am::ChangeHash> for ChangeHash {
    fn from(value: am::ChangeHash) -> Self {
        Self(value.0.to_vec())
    }
}

impl<'a> From<&'a am::ChangeHash> for ChangeHash {
    fn from(value: &'a am::ChangeHash) -> Self {
        Self(value.0.to_vec())
    }
}

uniffi::custom_newtype!(ChangeHash, Vec<u8>);
