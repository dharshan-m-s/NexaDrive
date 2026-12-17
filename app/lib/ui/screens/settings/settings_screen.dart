import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../services/api.dart';
import '../../../services/app_lock.dart';
import '../../../services/cache_maintenance.dart';
import '../../../services/cache_policy.dart';
import '../../../services/folder_access_policy.dart';
import '../../../services/session.dart';
import 'security_screen.dart';
import 'storage_cache_screen.dart';
import '../../../update/update_controller.dart';
import '../../widgets/nexa_expressive.dart';
import '../../widgets/nexa_grouped_list.dart';
import '../../widgets/nexa_list_tile.dart';
import '../../widgets/nexa_page.dart';
import '../../widgets/nexa_sheet.dart';
import '../admin/audit_log_screen.dart';
import '../admin/users_screen.dart';
import 'update_center_screen.dart';

class SettingsScreen extends StatefulWidget {
  final Session session;
  final Api api;
  final UpdateController updateController;
  final VoidCallback onLogout;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenTransfers;
  final VoidCallback onOpenNotifications;

  const SettingsScreen({
    super.key,
    required this.session,
    required this.api,
    required this.updateController,
    required this.onLogout,
    required this.onOpenSync,
    required this.onOpenTransfers,
    required this.onOpenNotifications,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  FolderAccessMode? _folderAccessMode;
  final AppLockService _appLock = AppLockService();
  bool? _appLockEnabled;
  bool _reduceAnimations = AppMotion.appReducedMotion;
  Duration _cacheRetention = CachePolicy.current.value;

  @override
  void initState() {
    super.initState();
    FolderAccessPolicy.mode().then((mode) {
      if (mounted) setState(() => _folderAccessMode = mode);
    });
    CachePolicy.current.addListener(_onCachePolicyChanged);
    if (Platform.isAndroid) {
      _appLock.isEnabled().then((value) {
        if (mounted) setState(() => _appLockEnabled = value);
      });
    }
  }

  @override
  void dispose() {
    CachePolicy.current.removeListener(_onCachePolicyChanged);
    super.dispose();
  }

  void _onCachePolicyChanged() {
    if (!mounted) return;
    setState(() => _cacheRetention = CachePolicy.current.value);
  }

  String get _initial {
    final name = widget.session.displayName?.trim().isNotEmpty == true
        ? widget.session.displayName!
        : (widget.session.username ?? 'N');
    return name.characters.first.toUpperCase();
  }

  Future<void> _changeTheme(BuildContext context) async {
    final current = widget.session.themeMode;
    final value = await showNexaSheet<String>(
      context,
      isScrollControlled: false,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const NexaSheetHeader(
              title: 'Appearance',
              subtitle: 'Choose how NexaDrive looks on this device',
            ),
            const SizedBox(height: AppDimens.space8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'system',
                  label: Text('System'),
                  icon: Icon(Icons.brightness_auto_rounded),
                ),
                ButtonSegment(
                  value: 'light',
                  label: Text('Light'),
                  icon: Icon(Icons.light_mode_rounded),
                ),
                ButtonSegment(
                  value: 'dark',
                  label: Text('Dark'),
                  icon: Icon(Icons.dark_mode_rounded),
                ),
              ],
              selected: <String>{current},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                if (selection.isEmpty) return;
                Navigator.pop(sheetContext, selection.first);
              },
            ),
            const SizedBox(height: AppDimens.space4),
            Text(
              'Appearance is applied to this device only.',
              style: AppTextStyle.bodySmall.copyWith(
                color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
    if (value == null || value == current) return;
    await widget.session.setThemeMode(value);
  }

  Future<void> _changeCacheRetention(BuildContext context) async {
    final selected = await showNexaSheet<Duration>(
      context,
      isScrollControlled: false,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const NexaSheetHeader(
              title: 'Cache retention',
              subtitle: 'How long regenerable files stay on this device',
            ),
            for (final option in CachePolicy.options)
              NexaListTile(
                title: CachePolicy.label(option),
                selected: option == _cacheRetention,
                showChevron: false,
                onTap: () => Navigator.pop(sheetContext, option),
              ),
            const SizedBox(height: AppDimens.space4),
            Text(
              'Sessions, sync state and transfer queues are never cleared by '
              'this setting.',
              style: AppTextStyle.bodySmall.copyWith(
                color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
    if (selected == null || selected == _cacheRetention) return;
    await CachePolicy.setRetention(selected);
    await CacheMaintenance.applySelection();
  }

  Future<void> _toggleAppLock(bool value) async {
    final ok = await _appLock.setEnabled(value);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(Icons.lock_outlined, size: AppDimens.iconMedium),
                SizedBox(width: AppDimens.space12),
                Expanded(
                  child: Text(
                    'This device has no screen lock. Set a PIN, pattern or '
                    'biometric in Android settings first.',
                  ),
                ),
              ],
            ),
          ),
        );
      return;
    }
    setState(() => _appLockEnabled = value);
    if (value) {
      final result = await _appLock.authenticate();
      if (!mounted) return;
      if (result != AppLockResult.unlocked) {
        await _appLock.setEnabled(false);
        if (mounted) setState(() => _appLockEnabled = false);
      }
    }
  }

  /// Persists the app-level motion preference and applies it immediately via
  /// AppMotion's notifier. Platform accessibility is checked separately at the
  /// point of use, so this switch can never override it.
  Future<void> _toggleReduceAnimations(bool value) async {
    await AppMotion.setReduceAnimations(value);
    if (!mounted) return;
    setState(() => _reduceAnimations = value);
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('signout_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirm == true) widget.onLogout();
  }

  Future<void> _showServerDialog(BuildContext context) async {
    final serverUrl = widget.session.serverUrl ?? '';
    final snack = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connected to'),
        content: Text(
          serverUrl.isEmpty ? 'Not configured' : serverUrl,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: serverUrl));
              Navigator.pop(context);
              snack.showSnackBar(
                const SnackBar(content: Text('Server address copied')),
              );
            },
            child: const Text('Copy address'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isAdmin = widget.session.role == 'admin';
    final session = widget.session;

    return NexaPage(
      title: 'Settings',
      bottomSafeArea: false,
      subtitle: session.username ?? '',
      scrollable: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Account hero: a primary-container card with an on-colour identity
          // mark, echoing the home hero without competing with it.
          Material(
            color: scheme.primaryContainer,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppShape.card),
            ),
            child: Ink(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    scheme.primaryContainer,
                    Color.lerp(
                      scheme.primaryContainer,
                      scheme.surfaceContainerHigh,
                      0.55,
                    )!,
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -44,
                    top: -54,
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 0.06,
                          child: NexaStateShape(
                            active: true,
                            color: scheme.onPrimaryContainer,
                            size: 170,
                            sides: 12,
                            child: const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppDimens.space20),
                    child: Row(
                      children: [
                        NexaStateShape(
                          active: true,
                          color: scheme.onPrimaryContainer,
                          size: AppDimens.iconTileLarge,
                          sides: 12,
                          child: Text(
                            _initial,
                            style: AppTextStyle.expressiveRow.copyWith(
                              fontSize: 20,
                              color: scheme.primaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppDimens.space16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                session.displayName ?? session.username ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.expressiveTitle.copyWith(
                                  fontSize: 24,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                              const SizedBox(height: AppDimens.space2),
                              Text(
                                _serverLine(session),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.bodyMedium.copyWith(
                                  color: scheme.onPrimaryContainer.withValues(
                                    alpha: 0.86,
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppDimens.space10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppDimens.space10,
                                  vertical: AppDimens.space4,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.onPrimaryContainer.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius:
                                      BorderRadius.circular(AppShape.pill),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isAdmin
                                          ? Icons.admin_panel_settings_outlined
                                          : Icons.verified_user_outlined,
                                      size: AppDimens.iconSmall,
                                      color: scheme.onPrimaryContainer,
                                    ),
                                    const SizedBox(width: AppDimens.space4),
                                    Text(
                                      isAdmin ? 'Administrator' : 'Member',
                                      style: AppTextStyle.labelSmall.copyWith(
                                        color: scheme.onPrimaryContainer,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppDimens.space24),
          NexaGroupedList(
            header: 'General',
            children: [
              NexaListTile(
                icon: Icons.brightness_6_rounded,
                title: 'Appearance',
                subtitle: _themeLabel(session.themeMode),
                onTap: () => _changeTheme(context),
              ),
              NexaListTile(
                icon: Icons.animation_outlined,
                title: 'Reduce animations',
                subtitle: 'Immediate changes and short fades only',
                showChevron: false,
                trailing: Semantics(
                  label: 'Reduce animations',
                  child: Switch(
                    value: _reduceAnimations,
                    onChanged: _toggleReduceAnimations,
                  ),
                ),
              ),
              NexaListTile(
                icon: Icons.folder_shared_outlined,
                title: 'Folder access mode',
                subtitle: _folderAccessLabel(),
                onTap: () => _changeFolderAccessMode(context),
              ),
              NexaListTile(
                icon: Icons.cached_rounded,
                title: 'Cache retention',
                subtitle:
                    'Clear regenerable files after ${CachePolicy.label(_cacheRetention)}',
                onTap: () => _changeCacheRetention(context),
              ),
              NexaListTile(
                icon: Icons.storage_rounded,
                title: 'Storage & cache',
                subtitle: 'Measured disk usage and cleanup',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StorageCacheScreen(),
                    ),
                  );
                },
              ),
              NexaListTile(
                icon: Icons.security_rounded,
                title: 'Security',
                subtitle: 'Sessions and sign-in devices',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SecurityScreen(
                        session: session,
                        api: widget.api,
                      ),
                    ),
                  );
                },
              ),
              if (Platform.isAndroid && _appLockEnabled != null)
                NexaListTile(
                  icon: Icons.lock_outline_rounded,
                  title: 'App Lock',
                  subtitle: _appLockEnabled == true
                      ? 'Locked with your device screen lock'
                      : 'Off',
                  showChevron: false,
                  trailing: Semantics(
                    label: 'App Lock',
                    child: Switch(
                      value: _appLockEnabled == true,
                      onChanged: _toggleAppLock,
                    ),
                  ),
                ),
              NexaListTile(
                icon: Icons.sync_rounded,
                title: 'Sync center',
                subtitle: 'Keep a local folder in step with the cloud',
                onTap: widget.onOpenSync,
              ),
              NexaListTile(
                icon: Icons.cloud_upload_outlined,
                title: 'Transfers',
                subtitle: 'Offline upload queue and progress',
                onTap: widget.onOpenTransfers,
              ),
              NexaListTile(
                icon: Icons.notifications_outlined,
                title: 'Notifications',
                subtitle: 'Backup and account alerts',
                onTap: widget.onOpenNotifications,
              ),
            ],
          ),
          NexaGroupedList(
            header: 'Server',
            children: [
              NexaListTile(
                icon: Icons.dns_outlined,
                title: 'Connected to',
                subtitle: session.serverUrl ?? 'Not configured',
                onTap: () => _showServerDialog(context),
              ),
            ],
          ),
          if (isAdmin) ...[
            NexaGroupedList(
              header: 'Admin',
              children: [
                NexaListTile(
                  icon: Icons.people_outline_rounded,
                  title: 'Users',
                  subtitle: 'Manage accounts and quotas',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => UsersScreen(api: widget.api),
                      ),
                    );
                  },
                ),
                NexaListTile(
                  icon: Icons.receipt_long_outlined,
                  title: 'Audit log',
                  subtitle: 'Review what happened and when',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AuditLogScreen(api: widget.api),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
          NexaGroupedList(
            header: 'About',
            children: [
              _UpdateCenterTile(controller: widget.updateController),
              NexaListTile(
                icon: Icons.info_outline_rounded,
                title: 'About NexaDrive',
                subtitle: 'Your files. Your server. Your private cloud.',
                onTap: () {
                  showAboutDialog(
                    context: context,
                    applicationName: 'NexaDrive',
                    applicationVersion:
                        widget.updateController.currentVersion?.toString(),
                    applicationLegalese:
                        'Your files. Your server. Your private cloud.',
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: AppDimens.spaceLg),
          SizedBox(
            height: AppDimens.touchTargetLarge,
            child: FilledButton.tonal(
              onPressed: () => _confirmLogout(context),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.errorContainer,
                foregroundColor: scheme.onErrorContainer,
                minimumSize: const Size.fromHeight(AppDimens.touchTargetLarge),
                shape: const StadiumBorder(),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.logout_rounded, size: AppDimens.iconMedium),
                  SizedBox(width: AppDimens.space8),
                  Text('Sign out'),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppDimens.space2xs),
        ],
      ),
    );
  }

  String _serverLine(Session session) {
    final host = Uri.tryParse(session.serverUrl ?? '')?.host ?? '';
    final user = session.username ?? '';
    if (host.isEmpty) return user;
    if (user.isEmpty) return host;
    return '$user · $host';
  }

  String _folderAccessLabel() {
    final mode = _folderAccessMode;
    return mode == FolderAccessMode.session ? 'Session' : 'Ongoing';
  }

  Future<void> _changeFolderAccessMode(BuildContext context) async {
    final choice = await showDialog<FolderAccessMode>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Folder access mode'),
        content: const Text(
          'Ongoing keeps the selected folder access granted after the '
          'app process ends. Session lets the access end when the app '
          'process is killed, and the folder must be selected again '
          'next launch.',
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(FolderAccessMode.ongoing),
            child: const Text('Ongoing'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(FolderAccessMode.session),
            child: const Text('Session'),
          ),
        ],
      ),
    );
    if (choice != null) {
      await FolderAccessPolicy.setMode(choice);
      if (mounted) {
        setState(() => _folderAccessMode = choice);
      }
    }
  }

  String _themeLabel(String mode) {
    switch (mode) {
      case 'light':
        return 'Light';
      case 'dark':
        return 'Dark';
      default:
        return 'System default';
    }
  }
}

class _UpdateCenterTile extends StatelessWidget {
  final UpdateController controller;
  const _UpdateCenterTile({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final brightness = Theme.of(context).brightness;
        final (subtitle, badge) = _statusFor(context, brightness);
        return NexaListTile(
          icon: Icons.system_update_alt_rounded,
          title: 'Update center',
          subtitle: subtitle,
          trailing: badge,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => UpdateCenterScreen(controller: controller),
              ),
            );
          },
        );
      },
    );
  }

  (String, Widget?) _statusFor(BuildContext context, Brightness brightness) {
    final primary = Theme.of(context).colorScheme.primary;

    switch (controller.status) {
      case UpdateStatus.updateAvailable:
        return (
          controller.manifestVersionLabel != null
              ? 'Update to ${controller.manifestVersionLabel}'
              : 'A new version is available',
          _badge(brightness, 'Update'),
        );
      case UpdateStatus.mandatory:
        return (
          'Required for continued use',
          _badge(brightness, 'Required'),
        );
      case UpdateStatus.paused:
        return ('Download paused', null);
      case UpdateStatus.downloading:
        final pct = (controller.progress * 100).round();
        return ('Downloading… $pct%', _dot(primary, 'In progress'));
      case UpdateStatus.checking:
        return ('Checking for updates…', _dot(primary, 'In progress'));
      case UpdateStatus.readyToInstall:
        return ('Update ready to install', null);
      case UpdateStatus.installingHandoff:
        return ('Installing update…', _dot(primary, 'In progress'));
      case UpdateStatus.completed:
        return ('New version installed', null);
      case UpdateStatus.failed:
      case UpdateStatus.offline:
      case UpdateStatus.unsupported:
      case UpdateStatus.cancelled:
        return ('Check for app updates', null);
      case UpdateStatus.upToDate:
        return (
          controller.manifestVersionLabel != null
              ? 'Up to date · ${controller.manifestVersionLabel}'
              : 'Up to date',
          null,
        );
      case UpdateStatus.verifying:
        return ('Verifying download…', _dot(primary, 'In progress'));
      case UpdateStatus.idle:
        return ('Check for app updates', null);
      case UpdateStatus.needsUserAction:
        return ('Grant install permission', null);
    }
  }

  Widget _badge(Brightness brightness, String label) {
    return Badge(
      backgroundColor: AppColors.warningContainerFor(brightness),
      label: Text(
        label,
        style: AppTextStyle.labelSmall.copyWith(
          color: AppColors.onWarningContainerFor(brightness),
        ),
      ),
    );
  }

  Widget _dot(Color color, String label) {
    return Semantics(
      label: label,
      child: Container(
        width: AppDimens.space8,
        height: AppDimens.space8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}
