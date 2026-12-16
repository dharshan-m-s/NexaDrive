import 'package:flutter/material.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_components.dart';

class TrashScreen extends StatefulWidget {
  final Api api;
  const TrashScreen({super.key, required this.api});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<Map<String, dynamic>> _items = [];
  final Set<String> _selectedIds = <String>{};
  bool _loading = true;
  bool _emptying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.api.trash();
      if (!mounted) return;
      setState(() {
        _items = items;
        final ids = items.map((item) => item['id']?.toString() ?? '').toSet();
        _selectedIds.removeWhere((id) => !ids.contains(id));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // A failed load must never render as "Trash is empty".
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Trash could not be loaded. Check your connection.';
        _loading = false;
      });
    }
  }

  void _toggleSelectAll() {
    setState(() {
      if (_items.isNotEmpty && _selectedIds.length == _items.length) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(_items.map((item) => item['id'].toString()));
      }
    });
  }

  void _toggleItem(String id, bool selected) {
    setState(() {
      if (selected) {
        _selectedIds.add(id);
      } else {
        _selectedIds.remove(id);
      }
    });
  }

  Future<void> _restore(String id) async {
    try {
      await widget.api.restoreTrash(id);
      if (!mounted) return;
      setState(() {
        _items.removeWhere((item) => item['id']?.toString() == id);
        _selectedIds.remove(id);
      });
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _delete(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(Icons.delete_forever_outlined, color: scheme.error),
          title: const Text('Delete forever?'),
          content: const Text(
            'This cannot be undone. The file will be permanently removed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              child: const Text('Delete forever'),
            ),
          ],
        );
      },
    );
    if (confirm != true) return;
    try {
      await widget.api.permanentlyDeleteTrash(id);
      if (!mounted) return;
      setState(() {
        _items.removeWhere((item) => item['id']?.toString() == id);
        _selectedIds.remove(id);
      });
      _toast('Permanently deleted');
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _deleteMany({required bool all}) async {
    final targets = all
        ? List<Map<String, dynamic>>.of(_items)
        : _items
            .where((item) => _selectedIds.contains(item['id']?.toString()))
            .toList(growable: false);
    if (targets.isEmpty || _emptying) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(Icons.delete_forever_outlined, color: scheme.error),
          title: Text(all ? 'Empty Trash?' : 'Delete selected items?'),
          content: Text(
            'Permanently delete ${targets.length} '
            '${targets.length == 1 ? 'item' : 'items'}? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              child: Text(all ? 'Empty trash' : 'Delete selected'),
            ),
          ],
        );
      },
    );
    if (confirm != true || !mounted) return;

    setState(() => _emptying = true);
    final failedIds = <String>{};
    var next = 0;
    Future<void> worker() async {
      while (true) {
        if (next >= targets.length) return;
        final item = targets[next++];
        final id = item['id']?.toString();
        if (id == null || id.isEmpty) continue;
        try {
          await widget.api.permanentlyDeleteTrash(id);
        } catch (_) {
          failedIds.add(id);
        }
      }
    }

    final workers = targets.length < 4 ? targets.length : 4;
    await Future.wait(List<Future<void>>.generate(workers, (_) => worker()));
    if (!mounted) return;

    final deleted = targets.length - failedIds.length;
    setState(() {
      _items.removeWhere(
        (item) => !failedIds.contains(item['id']?.toString()),
      );
      _selectedIds
        ..clear()
        ..addAll(failedIds);
      _emptying = false;
    });
    _toast(
      failedIds.isEmpty
          ? 'Trash emptied'
          : '$deleted deleted · ${failedIds.length} could not be deleted',
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          shape: const StadiumBorder(),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final bottomClearance = MediaQuery.paddingOf(context).bottom;
    final allSelected =
        _items.isNotEmpty && _selectedIds.length == _items.length;
    final deleteAll = _selectedIds.isEmpty || allSelected;

    return NexaPage(
      title: 'Trash',
      bottomSafeArea: false,
      subtitle: 'Deleted items are kept for 30 days',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_loading && _error == null && _items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppDimens.space16),
              child: _RecoveryBar(
                count: _items.length,
                selectedCount: _selectedIds.length,
                allSelected: allSelected,
                busy: _emptying,
                destructiveLabel: deleteAll ? 'Empty' : 'Delete',
                onSelectAll: _toggleSelectAll,
                onDelete: () => _deleteMany(all: deleteAll),
              ),
            ),
          Expanded(
            child: NexaStateSwitcher(
              stateKey: ValueKey(_bodyState),
              child: _loading
                  ? const NexaLoadingBlock()
                  : _error != null
                      ? NexaEmptyState(
                          icon: Icons.cloud_off_rounded,
                          title: 'Can’t load Trash',
                          hint: _error,
                          actionLabel: 'Retry',
                          onAction: load,
                        )
                      : _items.isEmpty
                          ? const NexaEmptyState(
                              icon: Icons.delete_outline_rounded,
                              title: 'Trash is empty',
                              hint:
                                  'Deleted files and folders will show up here.',
                            )
                          : RefreshIndicator(
                              onRefresh: load,
                              child: ListView(
                                padding: EdgeInsets.only(
                                  bottom: bottomClearance > AppDimens.space24
                                      ? bottomClearance
                                      : AppDimens.space24,
                                ),
                                children: [
                                  NexaGroupedList(
                                    header: 'Recently deleted',
                                    children: [
                                      for (final item in _items)
                                        _TrashRow(
                                          item: item,
                                          selectionActive:
                                              _selectedIds.isNotEmpty,
                                          selected: _selectedIds.contains(
                                            item['id']?.toString() ?? '',
                                          ),
                                          onSelected: (value) => _toggleItem(
                                            item['id']?.toString() ?? '',
                                            value,
                                          ),
                                          onRestore: () => _restore(
                                            item['id']?.toString() ?? '',
                                          ),
                                          onDelete: () => _delete(
                                            item['id']?.toString() ?? '',
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
            ),
          ),
        ],
      ),
    );
  }

  String get _bodyState => _loading
      ? 'loading'
      : _error != null
          ? 'error'
          : _items.isEmpty
              ? 'empty'
              : 'content';
}

/// The recovery bar: how much is here, what is selected, and the one
/// destructive action. The count is the expressive voice; the actions stay
/// pills so a mis-tap on "Empty" never looks like the ordinary button beside
/// it.
class _RecoveryBar extends StatelessWidget {
  final int count;
  final int selectedCount;
  final bool allSelected;
  final bool busy;
  final String destructiveLabel;
  final VoidCallback onSelectAll;
  final VoidCallback onDelete;

  const _RecoveryBar({
    required this.count,
    required this.selectedCount,
    required this.allSelected,
    required this.busy,
    required this.destructiveLabel,
    required this.onSelectAll,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return NexaExpressiveCard(
      radius: AppShape.card,
      padding: const EdgeInsets.all(AppDimens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$count ${count == 1 ? 'item' : 'items'}',
            style: AppTextStyle.groupTitle.copyWith(
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: AppDimens.space2),
          Text(
            selectedCount == 0
                ? 'Restore them, or remove them permanently.'
                : '$selectedCount selected',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.bodySmall.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppDimens.space12),
          // Actions get their own row so the summary text is never truncated
          // beside two buttons on a narrow phone.
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: AppDimens.touchTarget,
                  child: TextButton.icon(
                    onPressed: busy ? null : onSelectAll,
                    icon: Icon(
                      allSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                      size: AppDimens.iconSmall,
                    ),
                    label: Text(allSelected ? 'Clear' : 'Select'),
                    style: TextButton.styleFrom(
                      shape: const StadiumBorder(),
                      foregroundColor: scheme.onSecondaryContainer,
                      backgroundColor: scheme.secondaryContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space12,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppDimens.space8),
              Expanded(
                child: SizedBox(
                  height: AppDimens.touchTarget,
                  child: FilledButton(
                    onPressed: busy ? null : onDelete,
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space12,
                      ),
                    ),
                    child: busy
                        ? SizedBox(
                            width: AppDimens.iconSmall,
                            height: AppDimens.iconSmall,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onError,
                            ),
                          )
                        : Text(destructiveLabel),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One trashed entry as a Material 3 tonal surface row.
class _TrashRow extends StatelessWidget {
  final Map<String, dynamic> item;
  final bool selectionActive;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  const _TrashRow({
    required this.item,
    required this.selectionActive,
    required this.selected,
    required this.onSelected,
    required this.onRestore,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isFolder = FileEntry.kindOf(item) == 'folder';
    final name = item['name']?.toString() ?? 'deleted item';
    final deletedAt = Format.relTime(
      DateTime.tryParse(item['deleted_at']?.toString() ?? ''),
    );
    final title = Text(
      name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.expressiveRow.copyWith(color: scheme.onSurface),
    );
    final subtitle = Text(
      'Deleted $deletedAt',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.bodyMedium.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );
    final leading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selectionActive) ...[
          Checkbox(
            value: selected,
            onChanged: (value) => onSelected(value ?? false),
            semanticLabel: 'Select $name',
          ),
          const SizedBox(width: AppDimens.space4),
        ],
        SizedBox(
          width: AppDimens.iconTile,
          height: AppDimens.iconTile,
          child: Center(
            child: isFolder
                ? const NexaFileGlyph.folder(size: 38)
                : NexaFileGlyph(
                    name: name,
                    type: item['type']?.toString(),
                    size: 38,
                  ),
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Restore',
          icon: Icon(Icons.restore_rounded, color: scheme.primary),
          onPressed: onRestore,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.space4),
        ),
        IconButton(
          tooltip: 'Delete forever',
          icon: const Icon(Icons.delete_forever_outlined),
          color: scheme.error,
          onPressed: onDelete,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.space4),
        ),
      ],
    );

    // Checkboxes appear once selection starts, so the resting row keeps its
    // full width for the filename; tapping any row starts or toggles selection.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Two 48 dp touch targets beside a 44 dp glyph leave too little width
        // for a filename on a 320 dp phone. Drop the actions under the name
        // there instead of breaking the name mid-word.
        if (constraints.maxWidth < 360) {
          return Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => onSelected(!selected),
              borderRadius: BorderRadius.circular(AppDimens.radiusSmall),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDimens.space12,
                  AppDimens.space10,
                  AppDimens.space8,
                  AppDimens.space4,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    leading,
                    const SizedBox(width: AppDimens.space12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          title,
                          const SizedBox(height: AppDimens.space2),
                          subtitle,
                          const SizedBox(height: AppDimens.space4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: actions,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return NexaGroupTile(
          onTap: () => onSelected(!selected),
          leading: leading,
          title: name,
          subtitle: 'Deleted $deletedAt',
          showChevron: false,
          trailing: actions,
        );
      },
    );
  }
}
