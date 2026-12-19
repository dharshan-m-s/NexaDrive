import 'package:flutter/material.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/utils/format.dart';
import '../../../services/upload_item.dart';
import '../../../services/upload_manager.dart';
import '../../widgets/nexa_components.dart';

/// Offline upload queue — every pending transfer, its progress, and retry.
class TransfersScreen extends StatefulWidget {
  const TransfersScreen({super.key});

  @override
  State<TransfersScreen> createState() => _TransfersScreenState();
}

class _TransfersScreenState extends State<TransfersScreen> {
  late final UploadManager _manager;

  /// Whether the queue is in multi-select mode.
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _manager = UploadManager.current;
    _manager.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    _manager.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final ids = _manager.items().map((UploadItem item) => item.id).toSet();
    setState(() {
      _selected.removeWhere((String id) => !ids.contains(id));
      if (ids.isEmpty) _selecting = false;
    });
  }

  Future<void> _toggle(UploadItem item) async {
    switch (item.state) {
      case UploadState.paused:
        await _manager.resume(item.id);
      case UploadState.failed:
      case UploadState.cancelled:
        await _manager.retry(item.id);
      case UploadState.completed:
        break;
      case UploadState.queued:
      case UploadState.uploading:
      case UploadState.retrying:
        await _manager.pause(item.id);
    }
    _refresh();
  }

  Future<void> _remove(UploadItem item) async {
    final confirmed = await showNexaConfirmation(
      context: context,
      title: 'Remove upload',
      message: 'Remove "${item.name}" from the queue?',
      confirmText: 'Remove',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
    );
    if (confirmed != true) return;
    await _manager.remove(item.id);
    _refresh();
  }

  Future<void> _retryAll() async {
    await _manager.retryFailed();
    _refresh();
  }

  Future<void> _pauseAll() async {
    await _manager.pauseAll();
    _refresh();
  }

  Future<void> _resumeAll() async {
    await _manager.resumeAll();
    _refresh();
  }

  void _enterSelection() {
    setState(() {
      _selecting = true;
      _selected.clear();
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _toggleSelectAll(List<UploadItem> items) {
    setState(() {
      if (_selected.length == items.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(items.map((UploadItem item) => item.id));
      }
    });
  }

  Future<bool> _confirmDelete(int count, {required bool all}) async {
    final confirmed = await showNexaConfirmation(
      context: context,
      title: all ? 'Delete all transfers?' : 'Delete transfers?',
      message: all
          ? 'This cancels active uploads and clears all $count '
              'transfers from the queue. Files already uploaded stay '
              'on the server.'
          : 'Remove the $count selected '
              '${count == 1 ? 'transfer' : 'transfers'} from the queue? '
              'Active uploads will be cancelled.',
      confirmText: all ? 'Delete all' : 'Delete',
      isDestructive: true,
      icon: Icons.delete_sweep_outlined,
    );
    return confirmed ?? false;
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    if (!await _confirmDelete(_selected.length, all: false)) return;
    final ids = _selected.toList(growable: false);
    for (final id in ids) {
      await _manager.remove(id);
    }
    _exitSelection();
    _refresh();
  }

  Future<void> _deleteAll() async {
    final count = _manager.items().length;
    if (count == 0) return;
    if (!await _confirmDelete(count, all: true)) return;
    await _manager.removeAll();
    _exitSelection();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    // UploadManager clears completed transfers automatically. Filtering here
    // also covers the brief window before its cleanup timer fires.
    final items = _manager
        .items()
        .where((UploadItem item) => item.state != UploadState.completed)
        .toList(growable: false);
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          title: 'Transfers',
          subtitle: _selecting
              ? '${_selected.length} of ${items.length} selected'
              : _summary(items),
          leading: const NexaBackButton(),
          // Each header action is its own list entry, so the masthead can
          // space them evenly and move them to a second row on narrow screens
          // without squeezing the title.
          actions: _selecting
              ? [
                  NexaHeaderIconButton(
                    tooltip: _selected.length == items.length
                        ? 'Deselect all'
                        : 'Select all',
                    onPressed:
                        items.isEmpty ? null : () => _toggleSelectAll(items),
                    icon: _selected.length == items.length && items.isNotEmpty
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                  ),
                  NexaHeaderIconButton(
                    tooltip: 'Delete selected',
                    onPressed: _selected.isEmpty ? null : _deleteSelected,
                    icon: Icons.delete_outline_rounded,
                  ),
                  NexaHeaderIconButton(
                    tooltip: 'Cancel selection',
                    onPressed: _exitSelection,
                    icon: Icons.close_rounded,
                  ),
                ]
              : [
                  if (items.any((UploadItem item) =>
                      item.state == UploadState.uploading ||
                      item.state == UploadState.queued ||
                      item.state == UploadState.retrying))
                    NexaHeaderIconButton(
                      tooltip: 'Pause all',
                      onPressed: _pauseAll,
                      icon: Icons.pause_circle_outline_rounded,
                    )
                  else if (items.any(
                      (UploadItem item) => item.state == UploadState.paused))
                    NexaHeaderIconButton(
                      tooltip: 'Resume all',
                      onPressed: _resumeAll,
                      icon: Icons.play_circle_outline_rounded,
                    ),
                  NexaHeaderIconButton(
                    tooltip: 'Select transfers',
                    onPressed: items.isEmpty ? null : _enterSelection,
                    icon: Icons.checklist_rounded,
                  ),
                  NexaActionMenuButton<String>(
                    tooltip: 'Queue actions',
                    sheetTitle: 'Transfers',
                    sheetSubtitle: 'Queue actions',
                    icon: Icons.more_vert_rounded,
                    groups: [
                      [
                        if (items.any((UploadItem item) =>
                            item.state == UploadState.failed))
                          const NexaMenuEntry(
                            value: 'retry',
                            icon: Icons.refresh_rounded,
                            label: 'Retry failed',
                          ),
                      ],
                      [
                        if (items.isNotEmpty)
                          const NexaMenuEntry(
                            value: 'deleteAll',
                            icon: Icons.delete_sweep_outlined,
                            label: 'Delete all transfers',
                            destructive: true,
                          ),
                      ],
                    ],
                    onSelected: (value) {
                      switch (value) {
                        case 'deleteAll':
                          _deleteAll();
                        case 'retry':
                          _retryAll();
                      }
                    },
                  ),
                ],
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            0,
            AppDimens.pageMargin,
            AppDimens.space24,
          ),
          body: _body(items),
        ),
      ),
    );
  }

  /// One-line state of the queue, so the page says more than its title.
  String _summary(List<UploadItem> items) {
    if (items.isEmpty) return 'Queue is empty';
    final active = items
        .where((UploadItem item) =>
            item.state == UploadState.queued ||
            item.state == UploadState.uploading ||
            item.state == UploadState.retrying)
        .length;
    final failed = items
        .where((UploadItem item) => item.state == UploadState.failed)
        .length;
    if (active == 0 && failed == 0) return '${items.length} completed';
    final parts = <String>[];
    if (active > 0) parts.add('$active active');
    if (failed > 0) parts.add('$failed failed');
    return '${parts.join(' · ')} of ${items.length}';
  }

  /// The body, cross-faded between states so a resolved queue settles in.
  Widget _body(List<UploadItem> items) => NexaStateSwitcher(
        stateKey: ValueKey(_bodyState(items)),
        child: _buildBody(items),
      );

  String _bodyState(List<UploadItem> items) =>
      items.isEmpty ? 'empty' : 'content';

  Widget _buildBody(List<UploadItem> items) {
    if (items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppDimens.pageMargin,
          AppDimens.space8,
          AppDimens.pageMargin,
          AppDimens.space24,
        ),
        children: [
          _TransfersHero(
            onBrowse: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: AppDimens.space12),
          const NexaGroupedSurface(
            header: 'Offline queue',
            children: [
              _QueueSupportRow(
                icon: Icons.offline_pin_outlined,
                title: 'Saved on this device',
                description:
                    'Uploads you start offline wait here safely until they can '
                    'be sent.',
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space12),
          const NexaGroupedSurface(
            header: 'Automatic',
            children: [
              _QueueSupportRow(
                icon: Icons.autorenew_rounded,
                tone: NexaTone.primary,
                active: true,
                title: 'Resume when online',
                description:
                    'Transfers continue by themselves when a connection '
                    'returns.',
              ),
              _QueueSupportRow(
                icon: Icons.cleaning_services_outlined,
                title: 'Clear after upload',
                description:
                    'Completed transfers leave the queue after they reach your '
                    'cloud.',
              ),
            ],
          ),
        ],
      );
    }
    final active = items
        .where((UploadItem item) =>
            item.state == UploadState.queued ||
            item.state == UploadState.uploading ||
            item.state == UploadState.retrying ||
            item.state == UploadState.paused)
        .toList();
    final failed = items
        .where((UploadItem item) =>
            item.state == UploadState.failed ||
            item.state == UploadState.cancelled)
        .toList();

    // One grouped surface with rounded joints, not a divided table.
    Widget group(List<UploadItem> entries) => NexaGroupedSurface(
          children: [
            for (final entry in entries)
              _TransferRow(
                item: entry,
                selecting: _selecting,
                selected: _selected.contains(entry.id),
                onSelect: _toggleSelected,
                onToggle: _toggle,
                onRemove: _remove,
              ),
          ],
        );

    final uploadingNow = active.any((item) =>
        item.state == UploadState.uploading ||
        item.state == UploadState.retrying);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space24,
      ),
      children: [
        _TransferSummary(active: active, failed: failed),
        const SizedBox(height: AppDimens.space16),
        if (active.isNotEmpty) ...[
          _Section(
            uploadingNow ? 'Uploading' : 'In queue',
            '${Format.bytes(active.fold<int>(0, (int s, UploadItem e) => s + e.transferred))} '
            'of ${Format.bytes(active.fold<int>(0, (int s, UploadItem e) => s + e.size))}',
          ),
          group(active),
        ],
        if (failed.isNotEmpty) ...[
          const SizedBox(height: AppDimens.space16),
          _Section('Needs attention', '${failed.length} failed'),
          group(failed),
        ],
      ],
    );
  }
}

/// Blue summary dashboard for an active queue. It reports only real queue
/// totals: bytes confirmed by the server, item counts by state and the overall
/// fraction already transferred.
class _TransferSummary extends StatelessWidget {
  final List<UploadItem> active;
  final List<UploadItem> failed;

  const _TransferSummary({required this.active, required this.failed});

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final panel = nexaPanelColors(NexaTone.tertiary, brightness);
    final ink = panel.content;
    final quiet = ink.withValues(alpha: 0.82);
    final total =
        active.fold<int>(0, (int sum, UploadItem item) => sum + item.size);
    final done = active.fold<int>(
        0, (int sum, UploadItem item) => sum + item.transferred);
    final progress = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    final uploading = active
        .where((item) =>
            item.state == UploadState.uploading ||
            item.state == UploadState.retrying)
        .length;
    final queued =
        active.where((item) => item.state == UploadState.queued).length;
    final paused =
        active.where((item) => item.state == UploadState.paused).length;

    return Material(
      color: panel.container,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.card),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -52,
            bottom: -66,
            child: NexaDecorativeShape(
              kind: NexaOrganicKind.deepFlower,
              color: ink,
              size: 180,
              opacity: 0.08,
              sides: 10,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppDimens.space16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: NexaMetricDisplay(
                        value: '${(progress * 100).round()}',
                        unit: '%',
                        label: 'Transfer progress',
                        icon: Icons.cloud_upload_outlined,
                        size: NexaMetricSize.medium,
                        color: ink,
                        quietColor: quiet,
                      ),
                    ),
                    const SizedBox(width: AppDimens.space12),
                    NexaProgressVisual(
                      value: progress,
                      style: NexaProgressStyle.arc,
                      size: 72,
                      strokeWidth: 9,
                      color: ink,
                      trackColor: ink.withValues(alpha: 0.18),
                      semanticLabel: 'Overall upload progress',
                      center: Icon(
                        Icons.arrow_upward_rounded,
                        color: ink,
                        size: 24,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppDimens.space12),
                Text(
                  active.isEmpty
                      ? '${failed.length} ${failed.length == 1 ? 'transfer needs' : 'transfers need'} attention'
                      : '${Format.bytes(done)} of ${Format.bytes(total)} across '
                          '${active.length} ${active.length == 1 ? 'transfer' : 'transfers'}',
                  style: AppTextStyle.callout.copyWith(color: quiet),
                ),
                const SizedBox(height: AppDimens.space12),
                Wrap(
                  spacing: AppDimens.space8,
                  runSpacing: AppDimens.space8,
                  children: [
                    _TransferStat(
                        label: 'Uploading', count: uploading, ink: ink),
                    _TransferStat(label: 'Queued', count: queued, ink: ink),
                    _TransferStat(label: 'Paused', count: paused, ink: ink),
                    _TransferStat(
                        label: 'Issues', count: failed.length, ink: ink),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TransferStat extends StatelessWidget {
  final String label;
  final int count;
  final Color ink;

  const _TransferStat({
    required this.label,
    required this.count,
    required this.ink,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space10,
        vertical: AppDimens.space6,
      ),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppShape.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$count',
            style: AppTextStyle.statValue.copyWith(
              fontSize: 17,
              height: 19 / 17,
              color: ink,
            ),
          ),
          const SizedBox(width: AppDimens.space6),
          Text(
            label,
            style: AppTextStyle.chipLabel.copyWith(color: ink),
          ),
        ],
      ),
    );
  }
}

/// Compact blue upload hero for an empty queue. The supporting queue facts
/// live in the grouped surfaces beneath it instead of stretching this panel.
class _TransfersHero extends StatelessWidget {
  final VoidCallback onBrowse;

  const _TransfersHero({required this.onBrowse});

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final panel = nexaPanelColors(NexaTone.tertiary, brightness);
    final ink = panel.content;
    final quiet = ink.withValues(alpha: 0.84);
    return Material(
      color: panel.container,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.card),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -52,
            bottom: -66,
            child: NexaDecorativeShape(
              kind: NexaOrganicKind.deepFlower,
              color: ink,
              size: 190,
              opacity: 0.10,
              sides: 10,
            ),
          ),
          Positioned(
            left: -44,
            top: -58,
            child: NexaDecorativeShape(
              kind: NexaOrganicKind.softScallop,
              color: ink,
              size: 150,
              opacity: 0.08,
              sides: 11,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppDimens.space20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final illustration = NexaOrganicShape(
                      kind: NexaOrganicKind.deepFlower,
                      color: ink.withValues(alpha: 0.16),
                      size: 64,
                      sides: 10,
                      child: Icon(
                        Icons.cloud_upload_outlined,
                        size: 30,
                        color: ink,
                      ),
                    );
                    final statusPill = Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space10,
                        vertical: AppDimens.space4,
                      ),
                      decoration: BoxDecoration(
                        color: ink.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(AppShape.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: ink,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: AppDimens.space6),
                          Text(
                            'Queue empty',
                            style: AppTextStyle.chipLabel.copyWith(color: ink),
                          ),
                        ],
                      ),
                    );
                    final title = Text(
                      'Nothing to transfer',
                      style: AppTextStyle.title2.copyWith(color: ink),
                    );
                    // Narrow phones keep the full title width so a long word
                    // never breaks mid-word inside the hero.
                    if (constraints.maxWidth < 280) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              illustration,
                              const SizedBox(width: AppDimens.space12),
                              statusPill,
                            ],
                          ),
                          const SizedBox(height: AppDimens.space8),
                          title,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        illustration,
                        const SizedBox(width: AppDimens.space12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              statusPill,
                              const SizedBox(height: AppDimens.space8),
                              title,
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: AppDimens.space12),
                Text(
                  'Files you upload from this device will appear here while '
                  'they are sent to your cloud.',
                  style: AppTextStyle.bodyMedium.copyWith(color: quiet),
                ),
                const SizedBox(height: AppDimens.space16),
                NexaActionButton(
                  variant: NexaActionVariant.primary,
                  fullWidth: true,
                  icon: Icons.folder_open_rounded,
                  label: 'Browse files',
                  backgroundColor: ink,
                  foregroundColor: panel.container,
                  onPressed: onBrowse,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One calm supporting row beneath the transfer hero.
class _QueueSupportRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final NexaTone tone;
  final bool active;

  const _QueueSupportRow({
    required this.icon,
    required this.title,
    required this.description,
    this.tone = NexaTone.neutral,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space16,
        vertical: AppDimens.space12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaExpressiveBadge(
            icon: icon,
            tone: tone,
            active: active,
            size: AppDimens.iconTile,
            iconSize: 20,
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: scheme.onSurface,
                    fontSize: 15,
                    height: 20 / 15,
                  ),
                ),
                const SizedBox(height: AppDimens.space2),
                Text(
                  description,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String detail;
  const _Section(this.title, this.detail);

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space4,
        AppDimens.space12,
        AppDimens.space4,
        AppDimens.space8,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: AppTextStyle.groupTitle.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
          Text(
            detail,
            style: AppTextStyle.chipLabel.copyWith(color: muted),
          ),
        ],
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  final UploadItem item;
  final bool selecting;
  final bool selected;
  final ValueChanged<String>? onSelect;
  final Future<void> Function(UploadItem)? onToggle;
  final Future<void> Function(UploadItem)? onRemove;

  const _TransferRow({
    required this.item,
    this.selecting = false,
    this.selected = false,
    this.onSelect,
    this.onToggle,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = item.state;
    final completed = state == UploadState.completed;
    final failed =
        state == UploadState.failed || state == UploadState.cancelled;
    final uploading =
        state == UploadState.uploading || state == UploadState.retrying;
    final paused = state == UploadState.paused;

    final Color statusColor;
    final Widget? trailing;
    if (failed) {
      statusColor = scheme.error;
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Retry',
            icon: Icon(Icons.refresh_rounded, color: statusColor),
            onPressed: onToggle == null ? null : () => onToggle!(item),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded),
            onPressed: onRemove == null ? null : () => onRemove!(item),
          ),
        ],
      );
    } else if (completed) {
      statusColor = scheme.primary;
      trailing = IconButton(
        tooltip: 'Remove',
        icon: const Icon(Icons.close_rounded),
        onPressed: onRemove == null ? null : () => onRemove!(item),
      );
    } else {
      statusColor = paused ? scheme.onSurfaceVariant : scheme.primary;
      trailing = IconButton(
        tooltip: paused ? 'Resume' : 'Pause',
        icon: Icon(
          paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
          color: statusColor,
        ),
        onPressed: onToggle == null ? null : () => onToggle!(item),
      );
    }

    return Column(
      children: [
        ListTile(
          onTap:
              selecting && onSelect != null ? () => onSelect!(item.id) : null,
          selected: selecting && selected,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppDimens.pageMargin,
            vertical: AppDimens.space4,
          ),
          minTileHeight: AppDimens.listHeight,
          leading: selecting
              ? Checkbox(
                  value: selected,
                  onChanged:
                      onSelect == null ? null : (_) => onSelect!(item.id),
                  semanticLabel: 'Select ${item.name}',
                )
              : uploading
                  ? SizedBox(
                      width: AppDimens.iconTile,
                      height: AppDimens.iconTile,
                      child: Center(
                        child: SizedBox(
                          width: AppDimens.iconMedium,
                          height: AppDimens.iconMedium,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: statusColor,
                          ),
                        ),
                      ),
                    )
                  : NexaExpressiveBadge(
                      // Shape is state: a queued transfer is a plain circle, a
                      // paused or finished one is active.
                      icon: completed
                          ? Icons.check_rounded
                          : failed
                              ? Icons.error_outline_rounded
                              : paused
                                  ? Icons.pause_rounded
                                  : Icons.cloud_upload_rounded,
                      tone: failed
                          ? NexaTone.error
                          : completed
                              ? NexaTone.primary
                              : NexaTone.tertiary,
                      active: completed || failed || uploading,
                      size: AppDimens.iconTile,
                      iconSize: AppDimens.iconMedium,
                    ),
          title: Text(
            item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.expressiveRow.copyWith(
              color: scheme.onSurface,
            ),
          ),
          subtitle: Text(
            _label(state, item),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.bodySmall.copyWith(
              color: failed ? statusColor : scheme.onSurfaceVariant,
            ),
          ),
          trailing: selecting ? null : trailing,
        ),
        if (!completed && !failed)
          Padding(
            padding: const EdgeInsets.only(
              left:
                  AppDimens.pageMargin + AppDimens.iconTile + AppDimens.space12,
              right: AppDimens.pageMargin,
              bottom: AppDimens.space12,
            ),
            child: Row(
              children: [
                Expanded(
                  child: NexaProgressVisual(
                    value: item.progress,
                    style: NexaProgressStyle.segmented,
                    segments: 12,
                    height: 9,
                    color: paused ? scheme.onSurfaceVariant : scheme.primary,
                    trackColor: scheme.surfaceContainerHighest,
                    semanticLabel: 'Upload progress for ${item.name}',
                  ),
                ),
                const SizedBox(width: AppDimens.space8),
                Text(
                  '${(item.progress.clamp(0.0, 1.0) * 100).round()}%',
                  style: AppTextStyle.chipLabel.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _label(UploadState state, UploadItem item) {
    switch (state) {
      case UploadState.completed:
        return 'Uploaded';
      case UploadState.failed:
        return item.error ?? 'Failed';
      case UploadState.cancelled:
        return 'Cancelled';
      case UploadState.paused:
        return 'Paused · ${Format.bytes(item.transferred)} of ${Format.bytes(item.size)}';
      case UploadState.uploading:
        return '${Format.bytes(item.transferred)} / ${Format.bytes(item.size)}';
      case UploadState.retrying:
        return 'Retrying…';
      case UploadState.queued:
        return 'Waiting…';
    }
  }
}
