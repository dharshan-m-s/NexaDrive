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
          headerAction: NexaSurface(
            level: NexaSurfaceLevel.floating,
            radius: AppDimens.radiusPill,
            padding: EdgeInsets.zero,
            child: IconButton(
              tooltip: 'Refresh audit log',
              onPressed: _loading ? null : load,
              icon: const Icon(Icons.refresh_rounded),
            ),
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
                    : NexaGroupedList(
                        children: [
                          for (final entry in _entries)
                            _AuditRow(
                              action: entry['action']?.toString() ?? '',
                              path: entry['path']?.toString() ?? '',
                              target: entry['target']?.toString() ?? '',
                              username: entry['actor']?.toString() ??
                                  entry['username']?.toString(),
                              outcome: entry['outcome']?.toString(),
                              createdAt: entry['created_at']?.toString(),
                            ),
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

/// A single audit entry rendered as a standard Material 3 list row.
class _AuditRow extends StatelessWidget {
  final String action;
  final String path;
  final String target;
  final String? username;
  final String? outcome;
  final String? createdAt;

  const _AuditRow({
    required this.action,
    required this.path,
    required this.target,
    required this.username,
    required this.outcome,
    required this.createdAt,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subject = target.isNotEmpty ? target : path;
    final label = subject.isEmpty
        ? auditActionLabel(action)
        : '${auditActionLabel(action)} · $subject';
    final who = (username == null || username!.isEmpty) ? 'unknown' : username!;
    final failed = outcome == 'denied' || outcome == 'failed';

    return NexaGroupTile(
      showChevron: false,
      onTap: null,
      leading: NexaStateShape(
        active: false,
        color: failed ? scheme.errorContainer : scheme.secondaryContainer,
        size: AppDimens.iconTile,
        child: Text(
          _initialOf(who),
          style: AppTextStyle.expressiveRow.copyWith(
            color:
                failed ? scheme.onErrorContainer : scheme.onSecondaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      title: label,
      subtitle:
          '$who · ${Format.shortDateTime(DateTime.tryParse(createdAt ?? ''))}',
      trailing: failed
          ? NexaChip.tonal(
              label: outcome == 'denied' ? 'Denied' : 'Failed',
              tintColor: scheme.errorContainer,
              tintForeground: scheme.onErrorContainer,
            )
          : null,
    );
  }

  static String _initialOf(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }
}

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
