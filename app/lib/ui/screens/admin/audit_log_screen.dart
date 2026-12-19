import 'package:flutter/material.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_components.dart';

class AuditLogScreen extends StatefulWidget {
  final Api api;
  const AuditLogScreen({super.key, required this.api});

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => _loading = true);
    try {
      final entries = await widget.api.audit();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          title: 'Audit log',
          subtitle: _entries.isEmpty
              ? null
              : '${_entries.length} event${_entries.length == 1 ? '' : 's'}',
          leading: const NexaBackButton(),
          headerAction: NexaHeaderIconButton(
            tooltip: 'Refresh audit log',
            onPressed: _loading ? null : load,
            icon: Icons.refresh_rounded,
          ),
          scrollable: true,
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            AppDimens.space8,
            AppDimens.pageMargin,
            AppDimens.space24,
          ),
          body: NexaStateSwitcher(
            stateKey: ValueKey(_bodyState),
            child: _loading
                ? const NexaLoadingBlock()
                : _entries.isEmpty
                    ? const NexaEmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No audit entries',
                        hint: 'Security events will be listed here.',
                      )
                    : _AuditHistory(
                        entries: [
                          for (final entry in _entries)
                            _AuditEntry.fromJson(entry),
                        ],
                      ),
          ),
        ),
      ),
    );
  }

  String get _bodyState => _loading
      ? 'loading'
      : _entries.isEmpty
          ? 'empty'
          : 'content';
}

/// One server audit entry, parsed once and grouped by its real timestamp.
class _AuditEntry {
  final String action;
  final String path;
  final String target;
  final String? actor;
  final String? outcome;
  final DateTime? createdAt;

  const _AuditEntry({
    required this.action,
    required this.path,
    required this.target,
    required this.actor,
    required this.outcome,
    required this.createdAt,
  });

  factory _AuditEntry.fromJson(Map<String, dynamic> json) => _AuditEntry(
        action: json['action']?.toString() ?? '',
        path: json['path']?.toString() ?? '',
        target: json['target']?.toString() ?? '',
        actor: json['actor']?.toString() ?? json['username']?.toString(),
        outcome: json['outcome']?.toString(),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      );

  bool get failed {
    final value = outcome?.toLowerCase();
    return value == 'denied' || value == 'failed';
  }

  String get who {
    final value = actor?.trim() ?? '';
    return value.isEmpty ? 'Unknown actor' : value;
  }

  String get when =>
      createdAt == null ? 'Time unavailable' : Format.shortDateTime(createdAt);

  String get subject => target.isNotEmpty ? target : path;

  String get label {
    final name = auditActionLabel(action);
    return subject.isEmpty ? name : '$name · $subject';
  }
}

/// Events are grouped under the real calendar date of their timestamp.
class _AuditHistory extends StatelessWidget {
  final List<_AuditEntry> entries;

  const _AuditHistory({required this.entries});

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<_AuditEntry>>{};
    for (final entry in entries) {
      final key = entry.createdAt == null
          ? 'Unknown date'
          : _dayLabel(entry.createdAt!);
      groups.putIfAbsent(key, () => []).add(entry);
    }

    final failed = entries.where((e) => e.failed).length;
    final children = <Widget>[
      NexaIllustratedPanel(
        contrasting: true,
        tone: NexaTone.secondary,
        size: NexaIllustratedSize.compact,
        icon: Icons.receipt_long_outlined,
        status: 'Audit trail',
        title: '${entries.length} ${entries.length == 1 ? 'event' : 'events'}',
        description: failed == 0
            ? 'Security, account and file activity recorded by your server.'
            : '$failed failed or denied ${failed == 1 ? 'event needs' : 'events need'} review.',
        silhouette: NexaOrganicKind.softScallop,
      ),
      const SizedBox(height: AppDimens.space16),
    ];
    for (final group in groups.entries) {
      if (children.length > 1) {
        children.add(const SizedBox(height: AppDimens.space12));
      }
      children.add(
        NexaGroupedSurface(
          header: group.key,
          children: [
            for (final entry in group.value) _AuditRow(entry: entry),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  static String _dayLabel(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }
}

/// One audit event: semantic icon badge, readable title, actor/time metadata
/// and a status pill only when the outcome needs one.
class _AuditRow extends StatelessWidget {
  final _AuditEntry entry;

  const _AuditRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = _categoryOf(entry.action, entry.failed);
    final tone = switch (category) {
      _AuditCategory.failed => NexaTone.error,
      _AuditCategory.destructive => NexaTone.error,
      _AuditCategory.account => NexaTone.secondary,
      _AuditCategory.regular => NexaTone.primary,
    };
    final active = category != _AuditCategory.regular;
    final titleColor = category == _AuditCategory.destructive && !entry.failed
        ? scheme.error
        : scheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space16,
        vertical: AppDimens.space12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaExpressiveBadge(
            icon: _iconFor(entry.action, failed: entry.failed),
            tone: tone,
            active: active,
            size: AppDimens.iconTile,
            iconSize: 22,
            sides: 10,
            semanticLabel: category == _AuditCategory.failed
                ? 'Failed event'
                : category == _AuditCategory.destructive
                    ? 'Destructive event'
                    : category == _AuditCategory.account
                        ? 'Account event'
                        : 'Successful event',
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.label,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(color: titleColor),
                ),
                const SizedBox(height: AppDimens.space4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: AppDimens.space4),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: entry.who,
                              style: AppTextStyle.bodySmall.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextSpan(
                              text: '  ·  ${entry.when}',
                              style: AppTextStyle.bodySmall.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (entry.failed) ...[
            const SizedBox(width: AppDimens.space8),
            NexaTonalPill(
              entry.outcome?.toLowerCase() == 'denied' ? 'Denied' : 'Failed',
              tone: NexaTone.error,
            ),
          ],
        ],
      ),
    );
  }

  static _AuditCategory _categoryOf(String action, bool failed) {
    if (failed) return _AuditCategory.failed;
    final token = action.trim().toLowerCase();
    if (_destructiveActions.contains(token)) {
      return _AuditCategory.destructive;
    }
    if (_accountActions.contains(token)) return _AuditCategory.account;
    return _AuditCategory.regular;
  }

  static IconData _iconFor(String action, {required bool failed}) {
    final token = action.trim().toLowerCase();
    if (failed && !_knownActions.contains(token)) {
      return Icons.gpp_maybe_outlined;
    }
    return switch (token) {
      'login' => Icons.login_rounded,
      'logout' || 'sign_out_everywhere' => Icons.logout_rounded,
      'create_user' => Icons.person_add_alt_1_rounded,
      'update_user' => Icons.manage_accounts_outlined,
      'delete_user' => Icons.person_remove_alt_1_rounded,
      'create_folder' => Icons.create_new_folder_outlined,
      'upload' => Icons.upload_rounded,
      'restore' => Icons.restore_rounded,
      'permanent_delete' => Icons.delete_forever_rounded,
      'delete_share' || 'shared_delete' => Icons.link_off_rounded,
      'sync_delete' => Icons.folder_delete_outlined,
      'file_delete' => Icons.delete_outline_rounded,
      _ => failed ? Icons.gpp_maybe_outlined : Icons.history_rounded,
    };
  }

  static const Set<String> _destructiveActions = {
    'permanent_delete',
    'delete_user',
    'delete_share',
    'shared_delete',
    'sync_delete',
    'file_delete',
  };

  static const Set<String> _accountActions = {
    'login',
    'logout',
    'sign_out_everywhere',
    'create_user',
    'update_user',
  };

  static const Set<String> _knownActions = {
    ..._destructiveActions,
    ..._accountActions,
    'create_folder',
    'upload',
    'restore',
  };
}

enum _AuditCategory { failed, destructive, account, regular }

/// Turns a server audit token (`file_delete`, `create_user`) into a readable
/// row title instead of showing the raw event name.
String auditActionLabel(String action) {
  const named = <String, String>{
    'login': 'Signed in',
    'logout': 'Signed out',
    'sign_out_everywhere': 'Signed out everywhere',
    'create_user': 'Created account',
    'update_user': 'Updated account',
    'delete_user': 'Deleted account',
    'create_folder': 'Created folder',
    'upload': 'Uploaded',
    'restore': 'Restored',
    'permanent_delete': 'Deleted permanently',
    'delete_share': 'Removed share',
    'shared_delete': 'Removed shared item',
    'sync_delete': 'Removed sync folder',
  };
  final token = action.trim();
  final known = named[token.toLowerCase()];
  if (known != null) return known;
  final words = token.replaceAll('_', ' ').trim();
  if (words.isEmpty) return 'Event';
  return words[0].toUpperCase() + words.substring(1);
}
