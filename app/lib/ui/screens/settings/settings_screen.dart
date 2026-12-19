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
import '../../widgets/nexa_button.dart';
import '../../widgets/nexa_expressive.dart';
import '../../widgets/nexa_organic_shape.dart';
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
    final confirm = await showNexaConfirmation(
      context: context,
      title: 'Sign out',
      message: 'Are you sure you want to sign out?',
      confirmText: 'Sign out',
      icon: Icons.logout_rounded,
    );
    if (confirm == true) widget.onLogout();
  }

  Future<void> _showServerDialog(BuildContext context) async {
    final serverUrl = widget.session.serverUrl ?? '';
    final snack = ScaffoldMessenger.of(context);
    final scheme = Theme.of(context).colorScheme;
    await showNexaSheet<void>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: 'Connected to',
              subtitle: 'Your NexaDrive server',
              icon: Icons.dns_outlined,
              onClose: () => Navigator.pop(sheetContext),
            ),
            const SizedBox(height: AppDimens.space12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppDimens.space12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(AppShape.control),
              ),
              child: SelectableText(
                serverUrl.isEmpty ? 'Not configured' : serverUrl,
                maxLines: 4,
                style: AppTextStyle.body.copyWith(
                  color: scheme.onSurface,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: AppDimens.space16),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: serverUrl));
                        Navigator.pop(sheetContext);
                        snack.showSnackBar(
                          const SnackBar(
                              content: Text('Server address copied')),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copy address'),
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('Done'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final isAdmin = widget.session.role == 'admin';
    final session = widget.session;
    final panel = nexaPanelColors(NexaTone.secondary, brightness);
    final panelInk = panel.content;
    final panelQuiet = panelInk.withValues(alpha: 0.82);

    return NexaPage(
      title: 'Settings',
      bottomSafeArea: false,
      subtitle: session.username ?? '',
      scrollable: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Account hero: a deliberately contrasting lavender panel with a
          // scalloped identity mark, role badge and account state.
          Material(
            color: panel.container,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppShape.card),
            ),
            child: InkWell(
              onTap: () => _showServerDialog(context),
              child: Stack(
                children: [
                  Positioned(
                    right: -60,
                    top: -70,
                    child: NexaDecorativeShape(
                      kind: NexaOrganicKind.deepFlower,
                      color: panelInk,
                      size: 210,
                      opacity: 0.12,
                      sides: 11,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppDimens.space20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NexaOrganicShape(
                              kind: NexaOrganicKind.deepFlower,
                              color: panelInk,
                              size: 76,
                              sides: 10,
                              child: Text(
                                _initial,
                                style: AppTextStyle.expressiveTitle.copyWith(
                                  fontSize: 30,
                                  color: panel.container,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppDimens.space10,
                                vertical: AppDimens.space4,
                              ),
                              decoration: BoxDecoration(
                                color: panelInk.withValues(alpha: 0.16),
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
                                    color: panelInk,
                                  ),
                                  const SizedBox(width: AppDimens.space4),
                                  Text(
                                    isAdmin ? 'Administrator' : 'Member',
                                    style: AppTextStyle.labelSmall.copyWith(
                                      color: panelInk,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppDimens.space16),
                        Text(
                          session.displayName ?? session.username ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.expressiveTitle.copyWith(
                            fontSize: 26,
                            height: 30 / 26,
                            color: panelInk,
                          ),
                        ),
                        const SizedBox(height: AppDimens.space2),
                        Text(
                          _serverLine(session),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.live.copyWith(color: panelQuiet),
                        ),
                        const SizedBox(height: AppDimens.space12),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: panelInk,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: AppDimens.space8),
                            Text(
                              'Signed in',
                              style: AppTextStyle.chipLabel.copyWith(
                                color: panelInk,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'Connection',
                              style: AppTextStyle.chipLabel.copyWith(
                                color: panelQuiet,
                              ),
                            ),
                            const SizedBox(width: AppDimens.space4),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: AppDimens.iconSmall,
                              color: panelQuiet,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppDimens.space20),
          NexaGroupedSurface(
            header: 'General',
            children: [
              NexaSettingsRow(
                icon: Icons.brightness_6_rounded,
                tone: NexaTone.secondary,
                title: 'Appearance',
                description: _themeLabel(session.themeMode),
                onTap: () => _changeTheme(context),
              ),
              NexaSettingsRow(
                icon: Icons.animation_outlined,
                tone: NexaTone.secondary,
                title: 'Reduce animations',
                description: 'Immediate changes and short fades only',
                switchValue: _reduceAnimations,
                onSwitchChanged: _toggleReduceAnimations,
              ),
              NexaSettingsRow(
                icon: Icons.folder_shared_outlined,
                tone: NexaTone.secondary,
                title: 'Folder access mode',
                description: _folderAccessLabel(),
                onTap: () => _changeFolderAccessMode(context),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'Storage & cache',
            tone: NexaTone.primary,
            children: [
              NexaSettingsRow(
                icon: Icons.cached_rounded,
                tone: NexaTone.primary,
                title: 'Cache retention',
                description:
                    'Clear regenerable files after ${CachePolicy.label(_cacheRetention)}',
                onTap: () => _changeCacheRetention(context),
              ),
              NexaSettingsRow(
                icon: Icons.storage_rounded,
                tone: NexaTone.primary,
                emphasized: true,
                title: 'Storage & cache',
                description: 'Measured disk usage and cleanup',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StorageCacheScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'Security',
            tone: NexaTone.secondary,
            children: [
              NexaSettingsRow(
                icon: Icons.security_rounded,
                tone: NexaTone.secondary,
                emphasized: true,
                title: 'Security',
                description: 'Sessions and sign-in devices',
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
                NexaSettingsRow(
                  icon: Icons.lock_outline_rounded,
                  tone: NexaTone.secondary,
                  title: 'App Lock',
                  description: _appLockEnabled == true
                      ? 'Locked with your device screen lock'
                      : 'Off',
                  switchValue: _appLockEnabled == true,
                  onSwitchChanged: _toggleAppLock,
                ),
            ],
          ),
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'Sync & transfers',
            children: [
              NexaSettingsRow(
                icon: Icons.sync_rounded,
                tone: NexaTone.primary,
                emphasized: true,
                title: 'Sync center',
                description: 'Keep a local folder in step with the cloud',
                onTap: widget.onOpenSync,
              ),
              NexaSettingsRow(
                icon: Icons.cloud_upload_outlined,
                tone: NexaTone.tertiary,
                title: 'Transfers',
                description: 'Offline upload queue and progress',
                onTap: widget.onOpenTransfers,
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'Notifications',
            tone: NexaTone.warm,
            children: [
              NexaSettingsRow(
                icon: Icons.notifications_outlined,
                tone: NexaTone.warm,
                emphasized: true,
                title: 'Notifications',
                description: 'Backup and account alerts',
                onTap: widget.onOpenNotifications,
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'Connection',
            children: [
              NexaSettingsRow(
                icon: Icons.dns_outlined,
                tone: NexaTone.tertiary,
                title: 'Connected to',
                description: session.serverUrl ?? 'Not configured',
                onTap: () => _showServerDialog(context),
              ),
            ],
          ),
          if (isAdmin) ...[
            const SizedBox(height: AppDimens.space16),
            NexaGroupedSurface(
              header: 'Administration',
              children: [
                NexaSettingsRow(
                  icon: Icons.people_outline_rounded,
                  tone: NexaTone.secondary,
                  title: 'Users',
                  description: 'Manage accounts and quotas',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => UsersScreen(api: widget.api),
                      ),
                    );
                  },
                ),
                NexaSettingsRow(
                  icon: Icons.receipt_long_outlined,
                  tone: NexaTone.secondary,
                  title: 'Audit log',
                  description: 'Review what happened and when',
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
          const SizedBox(height: AppDimens.space16),
          NexaGroupedSurface(
            header: 'About & updates',
            children: [
              _UpdateCenterTile(controller: widget.updateController),
              NexaSettingsRow(
                icon: Icons.info_outline_rounded,
                tone: NexaTone.neutral,
                title: 'About NexaDrive',
                description: 'Your files. Your server. Your private cloud.',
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
          NexaDestructiveButton(
            onPressed: () => _confirmLogout(context),
            fullWidth: true,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.logout_rounded, size: AppDimens.iconMedium),
                SizedBox(width: AppDimens.space8),
                Text('Sign out'),
              ],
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
    final choice = await showNexaSheet<FolderAccessMode>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: 'Folder access mode',
              subtitle: 'Choose how long folder access lasts',
              icon: Icons.folder_shared_outlined,
              onClose: () => Navigator.pop(sheetContext),
            ),
            const SizedBox(height: AppDimens.space8),
            Text(
              'Ongoing keeps the selected folder access granted after the '
              'app process ends. Session lets the access end when the app '
              'process is killed, and the folder must be selected again '
              'next launch.',
              style: AppTextStyle.bodySmall.copyWith(
                color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: AppDimens.space12),
            NexaSheetActionGroup(
              children: [
                NexaSheetAction(
                  icon: Icons.all_inclusive_rounded,
                  title: 'Ongoing',
                  subtitle: 'Access stays until you change it',
                  onTap: () =>
                      Navigator.pop(sheetContext, FolderAccessMode.ongoing),
                ),
                NexaSheetAction(
                  icon: Icons.timer_outlined,
                  title: 'Session',
                  subtitle: 'Access ends when the app process ends',
                  onTap: () =>
                      Navigator.pop(sheetContext, FolderAccessMode.session),
                ),
              ],
            ),
          ],
        ),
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
