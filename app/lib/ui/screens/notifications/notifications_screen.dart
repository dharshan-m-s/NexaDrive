import 'package:flutter/material.dart';

import '../../../core/design/app_dimensions.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_components.dart';

class NotificationsScreen extends StatefulWidget {
  final Api api;
  const NotificationsScreen({super.key, required this.api});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _unreadOnly = false;
  String? _error;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    _requestGeneration++;
    super.dispose();
  }

  Future<void> load() async {
    final generation = ++_requestGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.api.notifications(unreadOnly: _unreadOnly);
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _loading = false;
        _error = e is ApiException
            ? e.message
            : 'Notifications could not be loaded. Check your connection.';
      });
    }
  }

  Future<void> _markRead(String id) async {
    if (id.isEmpty) return;
    try {
      await widget.api.markNotificationRead(id);
      if (!mounted) return;
      if (_unreadOnly) {
        setState(() {
          _items.removeWhere((item) => item['id']?.toString() == id);
        });
      } else {
        setState(() {
          final index =
              _items.indexWhere((item) => item['id']?.toString() == id);
          if (index >= 0) {
            _items[index] = {..._items[index], 'read': true};
          }
        });
      }
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    }
  }

  Future<void> _markAllRead() async {
    if (_items.isEmpty || _loading) return;
    try {
      await widget.api.markAllNotificationsRead();
      if (!mounted) return;
      if (_unreadOnly) {
        setState(() => _items = const []);
      } else {
        setState(() {
          _items = _items
              .map((item) => {...item, 'read': true})
              .toList(growable: false);
        });
      }
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    }
  }

  void _showMessage(String message) {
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

  void _setScope(bool unreadOnly) {
    if (_unreadOnly == unreadOnly) return;
    setState(() {
      _unreadOnly = unreadOnly;
      _items = const [];
    });
    load();
  }

  @override
  Widget build(BuildContext context) {
    final unread = _items.where((item) => item['read'] != true).length;

    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: NexaPage(
          title: 'Notifications',
          subtitle: _loading
              ? 'Updating your inbox'
              : _error != null
                  ? 'Inbox unavailable'
                  : Format.count(_items.length, 'notification'),
          leading: const NexaBackButton(),
          headerAction: NexaHeaderIconButton(
            tooltip: 'Mark all as read',
            onPressed: unread == 0 || _loading ? null : _markAllRead,
            icon: Icons.done_all_rounded,
          ),
          padding: const EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            0,
            AppDimens.pageMargin,
            AppDimens.space24,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _NotificationScope(
                unreadOnly: _unreadOnly,
                totalCount: _items.length,
                unreadCount: unread,
                onChanged: _setScope,
              ),
              const SizedBox(height: AppDimens.space12),
              Expanded(
                child: NexaStateSwitcher(
                  stateKey: ValueKey(_bodyState),
                  child: _loading
                      ? const NexaLoadingBlock()
                      : _error != null
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.only(
                                top: AppDimens.space8,
                                bottom: AppDimens.space24,
                              ),
                              children: [
                                NexaContextualPanel(
                                  icon: Icons.cloud_off_rounded,
                                  tone: NexaTone.error,
                                  title: 'Notifications unavailable',
                                  message: _error!,
                                  actionLabel: 'Try again',
                                  onAction: load,
                                ),
                              ],
                            )
                          : _items.isEmpty
                              ? ListView(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.only(
                                    top: AppDimens.space8,
                                    bottom: AppDimens.space24,
                                  ),
                                  children: [
                                    NexaIllustratedPanel(
                                      contrasting: true,
                                      tone: _unreadOnly
                                          ? NexaTone.primary
                                          : NexaTone.secondary,
                                      icon: _unreadOnly
                                          ? Icons.done_all_rounded
                                          : Icons.notifications_none_rounded,
                                      status: _unreadOnly
                                          ? 'Unread'
                                          : 'Notifications',
                                      title: _unreadOnly
                                          ? 'You’re all caught up'
                                          : 'No notifications yet',
                                      description: _unreadOnly
                                          ? 'There are no unread alerts.'
                                          : 'Account and backup activity will appear here.',
                                      silhouette: NexaOrganicKind.softScallop,
                                    ),
                                  ],
                                )
                              : RefreshIndicator(
                                  onRefresh: load,
                                  child: ListView(
                                    physics:
                                        const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.only(
                                      bottom: AppDimens.space8,
                                    ),
                                    children: [
                                      NexaActivityTimeline(
                                        groups: _activityGroups(),
                                      ),
                                    ],
                                  ),
                                ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<NexaActivityGroup> _activityGroups() {
    final groups = <String, List<NexaActivityEntry>>{};
    for (final item in _items) {
      final created =
          DateTime.tryParse(item['created_at']?.toString() ?? '')?.toLocal();
      final label = _dateLabel(created);
      final read = item['read'] == true;
      final kind = item['kind']?.toString();
      final message = item['message']?.toString().trim() ?? '';
      final id = item['id']?.toString() ?? '';
      final entry = NexaActivityEntry(
        title: item['title']?.toString() ?? 'Notification',
        subtitle: message.isEmpty ? null : message,
        time: created == null ? null : Format.relTime(created),
        icon: _icon(kind),
        tone: _tone(kind),
        active: !read,
        trailing: read
            ? SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: Tooltip(
                    message: 'Read',
                    child: Icon(
                      Icons.check_circle_outline_rounded,
                      size: AppDimens.iconSmall,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            : IconButton(
                tooltip: 'Mark as read',
                visualDensity: VisualDensity.compact,
                onPressed: () => _markRead(id),
                icon: const Icon(Icons.mark_email_read_outlined),
              ),
      );
      groups.putIfAbsent(label, () => <NexaActivityEntry>[]).add(entry);
    }
    return [
      for (final entry in groups.entries)
        NexaActivityGroup(label: entry.key, entries: entry.value),
    ];
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return 'Earlier';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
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
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  NexaTone _tone(String? kind) {
    switch (kind) {
      case 'backup_completed':
        return NexaTone.primary;
      case 'backup_restore_ready':
        return NexaTone.warm;
      case 'backup_failed':
      case 'backup_restore_failed':
        return NexaTone.error;
      default:
        return NexaTone.secondary;
    }
  }

  String get _bodyState {
    if (_loading) return 'loading';
    if (_error != null) return 'error';
    return _items.isEmpty ? 'empty:$_unreadOnly' : 'content:$_unreadOnly';
  }
}

class _NotificationScope extends StatelessWidget {
  final bool unreadOnly;
  final int totalCount;
  final int unreadCount;
  final ValueChanged<bool> onChanged;

  const _NotificationScope({
    required this.unreadOnly,
    required this.totalCount,
    required this.unreadCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return NexaFilterBar<bool>(
      semanticsLabel: 'Notification scope',
      options: [
        NexaFilterOption<bool>(
          value: false,
          label: 'All activity',
          icon: Icons.inbox_outlined,
          count: totalCount,
        ),
        NexaFilterOption<bool>(
          value: true,
          label: 'Unread',
          icon: Icons.mark_email_unread_outlined,
          count: unreadCount,
        ),
      ],
      selected: unreadOnly,
      onSelected: onChanged,
    );
  }
}

IconData _icon(String? kind) {
  switch (kind) {
    case 'backup_completed':
      return Icons.backup_rounded;
    case 'backup_restore_ready':
      return Icons.restore_rounded;
    case 'backup_failed':
    case 'backup_restore_failed':
      return Icons.error_outline_rounded;
    default:
      return Icons.notifications_none_rounded;
  }
}
