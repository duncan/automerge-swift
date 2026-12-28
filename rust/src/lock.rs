//! Locks that keep working after a panic.
//!
//! UniFFI catches a Rust panic and reports it to Swift, as an error from functions that throw and as
//! a crash from those that don't. If the panic happens while a document or sync state is locked for
//! writing, the standard library marks the lock as poisoned, and every later attempt to take it
//! returns an error. Unwrapping that error would turn one panic into a panic on every later call,
//! so a document that hit one bug would fail on every throwing call and crash the app on the next
//! call that doesn't throw.
//!
//! These functions take the lock anyway, and clear the poison so later calls don't see it either.
//! automerge rolls back the pending change when an operation returns an error, but a panic partway
//! through an operation may leave the in-memory document in whatever state automerge reached. Calls that take in
//! changes from elsewhere use `restore_on_panic`, because a document with half of them saves data that won't load.

use std::{
    panic::{catch_unwind, resume_unwind, AssertUnwindSafe},
    sync::{RwLock, RwLockReadGuard, RwLockWriteGuard},
};

/// Locks `lock` for reading, even if a panic poisoned it.
pub(crate) fn read<T>(lock: &RwLock<T>) -> RwLockReadGuard<'_, T> {
    lock.read().unwrap_or_else(|poisoned| {
        lock.clear_poison();
        poisoned.into_inner()
    })
}

/// Locks `lock` for writing, even if a panic poisoned it.
pub(crate) fn write<T>(lock: &RwLock<T>) -> RwLockWriteGuard<'_, T> {
    lock.write().unwrap_or_else(|poisoned| {
        lock.clear_poison();
        poisoned.into_inner()
    })
}

/// Runs `f`, and puts the value back as it was if `f` panics. The panic carries on to UniFFI. Copying a document is cheap,
/// because the copies share their storage until one changes.
pub(crate) fn restore_on_panic<T: Clone, R>(value: &mut T, f: impl FnOnce(&mut T) -> R) -> R {
    let before = value.clone();
    catch_unwind(AssertUnwindSafe(|| f(value))).unwrap_or_else(|panic| {
        *value = before;
        resume_unwind(panic)
    })
}

/// Like `restore_on_panic`, and also puts the value back if `f` returns an error.
pub(crate) fn restore_on_failure<T: Clone, R, E>(
    value: &mut T,
    f: impl FnOnce(&mut T) -> Result<R, E>,
) -> Result<R, E> {
    let before = value.clone();
    let result = restore_on_panic(value, f);
    if result.is_err() {
        *value = before;
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_puts_the_value_back() {
        let mut value = vec![1];
        let result = catch_unwind(AssertUnwindSafe(|| {
            restore_on_panic(&mut value, |value| {
                value.push(2);
                panic!("simulated panic partway through a change");
            })
        }));
        assert!(result.is_err());
        assert_eq!(value, [1]);
        restore_on_panic(&mut value, |value| value.push(3));
        assert_eq!(value, [1, 3]);
    }

    #[test]
    fn an_error_puts_the_value_back() {
        let mut value = vec![1];
        let result: Result<(), &str> = restore_on_failure(&mut value, |value| {
            value.push(2);
            Err("simulated")
        });
        assert_eq!(result, Err("simulated"));
        assert_eq!(value, [1]);
    }

    #[test]
    fn a_panic_while_writing_does_not_break_later_locks() {
        let lock = RwLock::new(1);
        let result = catch_unwind(AssertUnwindSafe(|| {
            let mut value = write(&lock);
            *value = 2;
            panic!("simulated panic while holding the write lock");
        }));
        assert!(result.is_err());
        assert!(lock.is_poisoned());

        assert_eq!(*read(&lock), 2);
        assert!(!lock.is_poisoned());
        *write(&lock) = 3;
        assert_eq!(*read(&lock), 3);
    }
}
