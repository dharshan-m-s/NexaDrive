import 'package:flutter/material.dart';

import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_typography.dart';
import '../../../services/cache_policy.dart';
import '../../../services/storage_usage.dart';
import '../../../services/thumbnail_cache.dart';
import '../../widgets/nexa_components.dart';

/// Storage & cache management.
///
/// Shows the real measured disk usage: total application storage, the
/// total regenerable cache, the actual removable temporary files, the
/// persistent application data, the per-category breakdown, the current
/// retention setting, the thumbnail cache budget, and the last manual
/// cleanup.
/// The primary action clears only regenerable files.
class StorageCacheScreen extends StatefulWidget {
  /// Overridable measurement, so a visual test can render the real layout
  /// without a platform filesystem.
  final Future<StorageUsage> Function()? measureUsage;

  const StorageCacheScreen({super.key, this.measureUsage});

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
      final usage =
          await (widget.measureUsage ?? StorageUsageService.measure)();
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
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          title: 'Storage & cache',
          subtitle: usage == null
              ? 'Measuring application storage'
              : '${usage.totalHuman} used by the app',
          leading: const NexaBackButton(),
          headerAction: IconButton(
            tooltip: 'Refresh usage',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            0,
            AppDimens.pageMargin,
            AppDimens.space32,
          ),
          body: ListView(
            padding: EdgeInsets.zero,
            children: [
              _SummaryHero(usage: usage),
              if (_error != null) ...[
                const SizedBox(height: AppDimens.space12),
                _ErrorNote(message: _error!),
              ],
              NexaGroupedList(
                header: 'Breakdown',
                children: _breakdownChildren(context, usage),
              ),
              NexaGroupedList(
                header: 'By category',
                children: _categoryChildren(context, usage),
              ),
              NexaGroupedList(
                header: 'Retention',
                children: _retentionChildren(context, retention),
              ),
              const SizedBox(height: AppDimens.space8),
              _ClearAction(
                usage: usage,
                busy: _busy,
                lastFreed: _lastFreed,
                onClear: _confirmClear,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static List<Widget> _breakdownChildren(
    BuildContext context,
    StorageUsage? usage,
  ) {
    if (usage == null) {
      return const [
        NexaGroupTile(
          leadingIcon: Icons.hourglass_empty_rounded,
          title: 'Measuring storage usage…',
          showChevron: false,
        ),
      ];
    }
    var regenerable = 0;
    StorageUsageEntry? persistent;
    StorageUsageEntry? temporary;
    for (final entry in usage.entries) {
      if (entry.id != 'persistent_data') regenerable += entry.bytes;
      if (entry.id == 'persistent_data') persistent = entry;
      if (entry.id == 'temporary_files') temporary = entry;
    }
    return [
      NexaGroupTile(
        leadingIcon: Icons.autorenew_rounded,
        title: 'Regenerable cache',
        subtitle: 'Rebuilt automatically when needed',
        trailing: _Value(formatBytes(regenerable)),
        showChevron: false,
      ),
      NexaGroupTile(
        leadingIcon: Icons.delete_sweep_outlined,
        title: 'Removable temporary files',
        subtitle: 'Safe to clear at any time',
        trailing: _Value(temporary?.human ?? formatBytes(0)),
        showChevron: false,
      ),
      NexaGroupTile(
        leadingIcon: Icons.lock_outline_rounded,
        title: 'Persistent data',
        subtitle: 'Kept when the cache is cleared',
        trailing: _Value(persistent?.human ?? formatBytes(0)),
        showChevron: false,
      ),
    ];
  }

  static List<Widget> _categoryChildren(
    BuildContext context,
    StorageUsage? usage,
  ) {
    if (usage == null || usage.entries.isEmpty) {
      return const [
        NexaGroupTile(
          leadingIcon: Icons.category_outlined,
          title: 'No categories measured yet',
          showChevron: false,
        ),
      ];
    }
    return [
      for (final entry in usage.entries)
        NexaGroupTile(
          leadingIcon: entry.id == 'persistent_data'
              ? Icons.lock_outline_rounded
              : entry.id == 'temporary_files'
                  ? Icons.folder_delete_outlined
                  : Icons.image_outlined,
          title: entry.label,
          subtitle:
              '${entry.fileCount} ${entry.fileCount == 1 ? 'file' : 'files'}',
          trailing: _Value(entry.human),
          showChevron: false,
        ),
    ];
  }

  static List<Widget> _retentionChildren(
    BuildContext context,
    Duration retention,
  ) {
    final lastCleanup = StorageUsageService.lastCleanup;
    return [
      NexaGroupTile(
        leadingIcon: Icons.schedule_rounded,
        title: 'Cache retention',
        subtitle: 'How long regenerable files stay',
        trailing: _Value(CachePolicy.label(retention)),
        showChevron: false,
      ),
      NexaGroupTile(
        leadingIcon: Icons.photo_library_outlined,
        title: 'Thumbnail cache limit',
        subtitle:
            '${ThumbnailCache.maxEntries} entries · ${ThumbnailCache.maxBytes} bytes',
        showChevron: false,
      ),
      NexaGroupTile(
        leadingIcon: Icons.history_rounded,
        title: 'Last cleanup',
        subtitle:
            lastCleanup == null ? 'Never run' : '${lastCleanup.toLocal()}',
        showChevron: false,
      ),
    ];
  }
}

/// A small tabular value at the end of a row.
class _Value extends StatelessWidget {
  const _Value(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTextStyle.expressiveRow.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// The measured total, as the one number this page is about.
class _SummaryHero extends StatelessWidget {
  const _SummaryHero({required this.usage});

  final StorageUsage? usage;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = usage?.totalBytes ?? 0;
    final files = usage?.totalFiles ?? 0;
    final data = usage;
    final segments = <NexaUsageSegment>[];
    if (data != null && total > 0) {
      const tones = [
        NexaTone.primary,
        NexaTone.secondary,
        NexaTone.tertiary,
      ];
      var index = 0;
      for (final entry in data.entries) {
        if (entry.bytes <= 0) continue;
        final colors = nexaToneColors(tones[index % tones.length], scheme);
        segments.add(
          NexaUsageSegment(
            value: entry.bytes,
            color: colors.container,
            label: entry.label,
          ),
        );
        index++;
      }
    }
    return NexaExpressiveCard(
      tone: NexaTone.primary,
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space20,
        AppDimens.space16,
        AppDimens.space20,
        AppDimens.space20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'APPLICATION STORAGE',
            style: AppTextStyle.expressiveCaption.copyWith(
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: AppDimens.space8),
          Text(
            usage?.totalHuman ?? formatBytes(total),
            style: AppTextStyle.expressiveMetric.copyWith(
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: AppDimens.space4),
          Text(
            '$files ${files == 1 ? 'file' : 'files'} on this device',
            style: AppTextStyle.bodyMedium.copyWith(
              color: scheme.onPrimaryContainer.withValues(alpha: 0.78),
            ),
          ),
          const SizedBox(height: AppDimens.space16),
          NexaUsageBar(segments: segments, total: total),
        ],
      ),
    );
  }
}

/// A quiet inline error. It never replaces the measured data.
class _ErrorNote extends StatelessWidget {
  const _ErrorNote({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return NexaExpressiveCard(
      tone: NexaTone.error,
      padding: const EdgeInsets.all(AppDimens.space16),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Text(
              message,
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ],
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
    return NexaExpressiveCard(
      padding: const EdgeInsets.all(AppDimens.space20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Clear regenerable cache',
            style: AppTextStyle.groupTitle.copyWith(color: scheme.onSurface),
          ),
          const SizedBox(height: AppDimens.space4),
          Text(
            'Removes about ${formatBytes(removable)} of cache and temporary '
            'files. Persistent application data is kept.',
            style: AppTextStyle.bodyMedium.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (lastFreed != null) ...[
            const SizedBox(height: AppDimens.space4),
            Text(
              'Last cleanup freed ${formatBytes(lastFreed!)}.',
              style: AppTextStyle.bodySmall.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppDimens.space16),
          SizedBox(
            height: AppDimens.touchTarget,
            child: FilledButton.icon(
              onPressed: busy ? null : onClear,
              icon: busy
                  ? const SizedBox(
                      width: AppDimens.iconSmall,
                      height: AppDimens.iconSmall,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cleaning_services_outlined),
              label: const Text('Clear regenerable cache'),
            ),
          ),
        ],
      ),
    );
  }
}
