import 'package:flutter/material.dart';

import '../../../core/design/app_typography.dart';
import '../../../services/cache_policy.dart';
import '../../../services/storage_usage.dart';
import '../../../services/thumbnail_cache.dart';

/// Storage & cache management.
///
/// Shows the real measured disk usage: total application storage, the
/// total regenerable cache, the actual removable temporary files, the
/// persistent application data, the per-category breakdown, the current
/// retention setting, the thumbnail cache budget, and the last manual
/// cleanup.
/// The primary action clears only regenerable files.
class StorageCacheScreen extends StatefulWidget {
  const StorageCacheScreen({super.key});

  @override
  State<StorageCacheScreen> createState() => _StorageCacheScreenState();
}

class _StorageCacheScreenState extends State<StorageCacheScreen> {
  StorageUsage? _usage;
  bool _busy = false;
  String? _error;
  int? _lastFreed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final usage = await StorageUsageService.measure();
      if (!mounted) return;
      setState(() {
        _usage = usage;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Storage usage could not be measured.');
      }
    }
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear regenerable cache'),
        content: const Text(
          'This removes the thumbnail cache and other regenerable cache files, '
          'plus NexaDrive-managed temporary files. Persistent application '
          'data is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final freed = await StorageUsageService.clearRegenerableCache();
      // clearRegenerableCache refreshes the measurement and records the
      // cleanup time.
      if (mounted) {
        setState(() {
          _lastFreed = freed;
          _error = null;
        });
      }
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is Exception ? e.toString() : 'Cleanup failed.';
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final usage = _usage;
    final retention = CachePolicy.current.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Storage & cache'),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SummaryCard(usage: usage),
          const SizedBox(height: 16),
          _BreakdownCard(usage: usage),
          const SizedBox(height: 16),
          _CategoryList(usage: usage),
          if (_error != null) ...[
            const SizedBox(height: 16),
            _ErrorCard(message: _error!),
          ],
          const SizedBox(height: 16),
          _InfoList(retention: retention),
          const SizedBox(height: 24),
          _ClearAction(
            usage: usage,
            busy: _busy,
            lastFreed: _lastFreed,
            onClear: _confirmClear,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.usage});

  final StorageUsage? usage;

  @override
  Widget build(BuildContext context) {
    final usage = this.usage;
    final scheme = Theme.of(context).colorScheme;
    final total = usage?.totalBytes ?? 0;
    final files = usage?.totalFiles ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Total application storage',
              style: AppTextStyle.titleMedium.copyWith(
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${usage?.totalHuman ?? formatBytes(total)} · $files files',
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the required summary splits: total regenerable cache, actual
/// removable temporary files and persistent application data.
class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.usage});

  final StorageUsage? usage;

  @override
  Widget build(BuildContext context) {
    final usage = this.usage;
    final scheme = Theme.of(context).colorScheme;
    if (usage == null) {
      return const _EmptyCard('Measuring storage usage…');
    }
    int regenerable = 0;
    for (final entry in usage.entries) {
      if (entry.id != 'persistent_data') regenerable += entry.bytes;
    }
    StorageUsageEntry? persistent;
    for (final entry in usage.entries) {
      if (entry.id == 'persistent_data') persistent = entry;
    }
    StorageUsageEntry? temporary;
    for (final entry in usage.entries) {
      if (entry.id == 'temporary_files') temporary = entry;
    }
    final rows = <List<Widget>>[
      [
        Text(
          'Total regenerable cache',
          style: AppTextStyle.titleSmall.copyWith(
            color: scheme.onSurface,
          ),
        ),
        Text(formatBytes(regenerable)),
      ],
      [
        Text(
          'Actual removable temporary files',
          style: AppTextStyle.titleSmall.copyWith(
            color: scheme.onSurface,
          ),
        ),
        Text(temporary?.human ?? formatBytes(0)),
      ],
      [
        Text(
          'Persistent application data',
          style: AppTextStyle.titleSmall.copyWith(
            color: scheme.onSurface,
          ),
        ),
        Text(persistent?.human ?? formatBytes(0)),
      ],
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    row[0],
                    row[1],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({required this.usage});

  final StorageUsage? usage;

  @override
  Widget build(BuildContext context) {
    final usage = this.usage;
    if (usage == null) {
      return const _EmptyCard('Measuring storage usage…');
    }
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final entry in usage.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.label,
                            style: AppTextStyle.titleSmall.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                          Text(
                            '${entry.fileCount} file(s) · ${entry.human}',
                            style: AppTextStyle.bodySmall.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      entry.human,
                      style: AppTextStyle.bodySmall.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          style: AppTextStyle.bodyMedium.copyWith(
            color: scheme.error,
          ),
        ),
      ),
    );
  }
}

class _InfoList extends StatelessWidget {
  const _InfoList({required this.retention});

  final Duration retention;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lastCleanup = StorageUsageService.lastCleanup;
    final items = <List<String>>[
      ['Current retention', CachePolicy.label(retention)],
      [
        'Thumbnail cache limit',
        '${ThumbnailCache.maxEntries} entries, ${ThumbnailCache.maxBytes} bytes',
      ],
      [
        'Last cleanup',
        lastCleanup == null ? 'Never' : lastCleanup.toString(),
      ],
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      item[0],
                      style: AppTextStyle.bodySmall.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      item[1],
                      style: AppTextStyle.bodySmall.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ClearAction extends StatelessWidget {
  const _ClearAction({
    required this.usage,
    required this.busy,
    required this.lastFreed,
    required this.onClear,
  });

  final StorageUsage? usage;
  final bool busy;
  final int? lastFreed;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final removable = usage?.entries
            .where((e) => e.id != 'persistent_data')
            .fold<int>(0, (sum, e) => sum + e.bytes) ??
        0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Clear regenerable cache',
              style: AppTextStyle.titleMedium.copyWith(
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Removes regenerable cache files (about ${formatBytes(removable)}). '
              'Persistent application data is kept.',
              style: AppTextStyle.bodySmall.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (lastFreed != null) ...[
              const SizedBox(height: 4),
              Text(
                'Last cleanup freed $lastFreed bytes.',
                style: AppTextStyle.bodySmall.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : onClear,
              child: const Text('Clear regenerable cache'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          style: AppTextStyle.bodyMedium.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
