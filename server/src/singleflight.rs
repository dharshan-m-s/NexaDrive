use std::{
    collections::HashMap,
    hash::Hash,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use tokio::sync::OwnedMutexGuard;

use crate::error::AppError;

/// One async mutex per cache key, with idle entries removed on drop.
///
/// This gives cache misses singleflight behaviour: concurrent requests for the
/// same key wait for the first one instead of all doing the same expensive
/// scan or thumbnail generation. The map itself is keyed by user id or cache
/// key, so no per-user result is ever shared globally.
pub(crate) struct KeyedLocks<K> {
    map: Mutex<HashMap<K, KeyedLockEntry>>,
}

struct KeyedLockEntry {
    lock: Arc<tokio::sync::Mutex<()>>,
    /// Refreshed on every acquisition. A cancelled request never constructs a
    /// guard, so its map entry is reclaimed by `prune_idle` after this age.
    last_used: Instant,
}

impl<K> KeyedLocks<K> {
    pub(crate) fn new() -> Self {
        Self {
            map: Mutex::new(HashMap::new()),
        }
    }

    /// Removes entries that have been idle for `max_age`. Entries still held
    /// by a live request or waiter always stay, regardless of age.
    pub(crate) fn prune_idle(&self, max_age: Duration) -> usize {
        let Ok(mut map) = self.map.lock() else {
            return 0;
        };
        let now = Instant::now();
        let before = map.len();
        map.retain(|_, entry| {
            now.duration_since(entry.last_used) <= max_age || Arc::strong_count(&entry.lock) > 1
        });
        before - map.len()
    }
}

impl<K: Eq + Hash + Clone + Send + 'static> KeyedLocks<K> {
    /// Locks `key`. The returned guard owns its entry; when the last waiter
    /// drops it, the map entry disappears so the map cannot grow without bound.
    pub(crate) async fn lock(self: &Arc<Self>, key: K) -> Result<KeyedLockGuard<K>, AppError> {
        let lock = {
            let mut map = self.map.lock().map_err(|_| AppError::Internal)?;
            let entry = map.entry(key.clone()).or_insert_with(|| KeyedLockEntry {
                lock: Arc::new(tokio::sync::Mutex::new(())),
                last_used: Instant::now(),
            });
            entry.last_used = Instant::now();
            entry.lock.clone()
        };
        Ok(KeyedLockGuard {
            locks: self.clone(),
            key,
            guard: Some(lock.lock_owned().await),
        })
    }
}

/// Owned guard that removes an idle key entry on drop.
pub(crate) struct KeyedLockGuard<K: Eq + Hash> {
    locks: Arc<KeyedLocks<K>>,
    key: K,
    guard: Option<OwnedMutexGuard<()>>,
}

impl<K: Eq + Hash> Drop for KeyedLockGuard<K> {
    fn drop(&mut self) {
        // Release the async guard first, so the strong count reflects only the
        // map's Arc and any request that is already waiting on it.
        self.guard.take();
        if let Ok(mut map) = self.locks.map.lock()
            && map
                .get(&self.key)
                .is_some_and(|entry| Arc::strong_count(&entry.lock) == 1)
        {
            map.remove(&self.key);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[tokio::test]
    async fn an_idle_key_is_removed_from_the_map() {
        let locks = Arc::new(KeyedLocks::<u8>::new());
        {
            let _guard = locks.lock(1).await.unwrap();
            assert_eq!(locks.map.lock().unwrap().len(), 1);
        }
        assert!(locks.map.lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn concurrent_requests_for_one_key_are_serialized() {
        let locks = Arc::new(KeyedLocks::<u8>::new());
        let active = Arc::new(AtomicUsize::new(0));
        let peak = Arc::new(AtomicUsize::new(0));
        let mut tasks = Vec::new();
        for _ in 0..8 {
            let locks = locks.clone();
            let active = active.clone();
            let peak = peak.clone();
            tasks.push(tokio::spawn(async move {
                let _guard = locks.lock(7).await.unwrap();
                let now = active.fetch_add(1, Ordering::SeqCst) + 1;
                peak.fetch_max(now, Ordering::SeqCst);
                tokio::task::yield_now().await;
                active.fetch_sub(1, Ordering::SeqCst);
            }));
        }
        for task in tasks {
            task.await.unwrap();
        }
        assert_eq!(peak.load(Ordering::SeqCst), 1);
        assert!(locks.map.lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn different_keys_do_not_block_each_other() {
        let locks = Arc::new(KeyedLocks::<u8>::new());
        let first = locks.lock(1).await.unwrap();
        let second = locks.lock(2).await.unwrap();
        assert_eq!(locks.map.lock().unwrap().len(), 2);
        drop(first);
        drop(second);
        assert!(locks.map.lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn stale_idle_entries_are_pruned() {
        let locks = Arc::new(KeyedLocks::<u8>::new());
        locks.map.lock().unwrap().insert(
            1,
            KeyedLockEntry {
                lock: Arc::new(tokio::sync::Mutex::new(())),
                last_used: Instant::now() - Duration::from_secs(3600),
            },
        );
        assert_eq!(locks.prune_idle(Duration::from_secs(60)), 1);
        assert!(locks.map.lock().unwrap().is_empty());
    }
}
