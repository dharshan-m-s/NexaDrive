/// Small TTL-backed set used for UI negative caches.
///
/// A failed thumbnail forecast should not suppress retries forever. Entries
/// are checked on access, so an expired flag is dropped the next time the row
/// is painted or prefetched; no timer survives the widget's lifetime.
class TimedFlagSet<T> {
  TimedFlagSet({Duration? ttl, this.ttlProvider})
      : _fixedTtl = ttl ?? Duration.zero;

  /// Lifetime shared with the image pipeline's failure records, so changing
  /// cache retention affects both the bytes and their UI placeholders.
  final Duration _fixedTtl;
  final Duration Function()? ttlProvider;
  final Map<T, DateTime> _entries = <T, DateTime>{};

  Duration get ttl => ttlProvider?.call() ?? _fixedTtl;

  int get length => _entries.length;

  bool contains(T value) {
    final at = _entries[value];
    if (at == null) return false;
    final now = DateTime.now();
    if (now.difference(at) > ttl) {
      _entries.remove(value);
      return false;
    }
    return true;
  }

  void add(T value) => _entries[value] = DateTime.now();

  void remove(T value) => _entries.remove(value);

  void clear() => _entries.clear();

  /// Used by the periodic sweep so expired flags disappear even when a screen
  /// is not being rebuilt.
  void prune() {
    final cutoff = DateTime.now().subtract(ttl);
    _entries.removeWhere((_, at) => at.isBefore(cutoff));
  }
}
