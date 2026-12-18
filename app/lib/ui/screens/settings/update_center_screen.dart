import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../update/app_platform.dart';
import '../../../update/update_controller.dart';
import '../../widgets/nexa_button.dart';
import '../../widgets/nexa_expressive.dart';
import '../../widgets/nexa_organic_shape.dart';
import '../../widgets/nexa_page.dart';

/// The Update Center, rebuilt from scratch.
///
/// Architecture: the screen is a pure view of [UpdateController]. It never
/// performs an update operation itself — every button delegates to a
/// controller method, and every visual state maps 1:1 onto an
/// [UpdateStatus].
///
/// Typography contract: every text carries an explicit [AppTextStyle] role.
/// Nothing relies on an inherited [DefaultTextStyle], so no text can
/// accidentally render with a decoration it never asked for.
class UpdateCenterScreen extends StatefulWidget {
  final UpdateController controller;

  const UpdateCenterScreen({super.key, required this.controller});

  @override
  State<UpdateCenterScreen> createState() => _UpdateCenterScreenState();
}

class _UpdateCenterScreenState extends State<UpdateCenterScreen> {
  @override
  void initState() {
    super.initState();
    // The current version is read from the OS when the screen opens, so the
    // panel never shows a placeholder before the first manual check.
    if (widget.controller.currentVersion == null) {
      unawaited(widget.controller.refreshInstalledVersion());
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final status = controller.status;

        return NexaPage(
          title: 'Update center',
          subtitle: _subtitleText(controller, status),
          leading: const NexaBackButton(),
          scrollable: true,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _VersionPanel(controller: controller),
              const SizedBox(height: AppDimens.space16),
              _ActionArea(controller: controller, status: status),
              if (controller.manifest != null) ...[
                const SizedBox(height: AppDimens.space24),
                _ReleaseDetails(controller: controller),
              ],
              if (controller.manifest != null &&
                  !controller.manifest!.releaseNotes.isEmpty) ...[
                const SizedBox(height: AppDimens.space16),
                _ReleaseNotes(controller: controller),
              ],
              if (controller.manifest == null) ...[
                const SizedBox(height: AppDimens.space16),
                _AboutUpdates(controller: controller),
              ],
              const SizedBox(height: AppDimens.space24),
            ],
          ),
        );
      },
    );
  }
}

/// The page subtitle text: one line that always answers "what is happening".
String _subtitleText(UpdateController controller, UpdateStatus status) {
  switch (status) {
    case UpdateStatus.idle:
      return controller.latestKnownLabel != null
          ? 'Latest known version ${controller.latestKnownLabel}'
          : 'Check GitHub Releases for a newer version';
    case UpdateStatus.checking:
      return 'Contacting the release server…';
    case UpdateStatus.downloading:
      return 'Downloading the update…';
    case UpdateStatus.verifying:
      return 'Verifying the download…';
    case UpdateStatus.upToDate:
      final v = controller.manifestVersionLabel;
      return v != null
          ? 'You are on the latest version $v.'
          : 'Everything is up to date.';
    case UpdateStatus.updateAvailable:
      return 'A new version is ready to download.';
    case UpdateStatus.mandatory:
      return 'This release is required to keep using NexaDrive.';
    case UpdateStatus.paused:
      return 'Paused — your progress is kept.';
    case UpdateStatus.readyToInstall:
      return 'The verified installer is ready.';
    case UpdateStatus.installingHandoff:
      return 'Finish the installation, then come back.';
    case UpdateStatus.completed:
      return 'The update is installed.';
    case UpdateStatus.cancelled:
      return 'The download was cancelled.';
    case UpdateStatus.failed:
      return 'The update could not be completed.';
    case UpdateStatus.offline:
      return 'Offline — the release list is unavailable.';
    case UpdateStatus.unsupported:
      return 'Updates are not supported on this setup.';
    case UpdateStatus.needsUserAction:
      return 'Android needs permission to install the update.';
  }
}

/// Semantic families used by the status card. Every tone resolves to a
/// Material 3 foreground/container pair; no screen owns raw colors.
enum _StatusTone { primary, success, warning, error }

Color _statusForeground(BuildContext context, _StatusTone tone) {
  final scheme = Theme.of(context).colorScheme;
  final brightness = Theme.of(context).brightness;
  return switch (tone) {
    _StatusTone.primary => scheme.primary,
    _StatusTone.success => AppColors.successFor(brightness),
    _StatusTone.warning => AppColors.warningFor(brightness),
    _StatusTone.error => scheme.error,
  };
}

/// The hero status card: the current update state, expressive version
/// figures and, while working, an integrated progress bar.
class _VersionPanel extends StatelessWidget {
  final UpdateController controller;

  const _VersionPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = controller.status;
    final (icon, headline, tone) = _visuals(status);
    final working = status == UpdateStatus.checking ||
        status == UpdateStatus.downloading ||
        status == UpdateStatus.verifying;
    final active = switch (status) {
      UpdateStatus.idle ||
      UpdateStatus.checking ||
      UpdateStatus.upToDate =>
        false,
      _ => true,
    };

    return Material(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.card),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -56,
            bottom: -68,
            child: NexaDecorativeShape(
              kind: NexaOrganicKind.deepFlower,
              color: scheme.primaryContainer,
              size: 184,
              opacity: 0.36,
              sides: 10,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppDimens.space20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StatusBadge(icon: icon, tone: tone, active: active),
                    const SizedBox(width: AppDimens.space12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'UPDATE STATUS',
                            style: AppTextStyle.expressiveCaption.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: AppDimens.space4),
                          Text(
                            headline,
                            style: AppTextStyle.title3.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppDimens.space16),
                _VersionLine(controller: controller, status: status),
                AnimatedSize(
                  duration: AppMotion.resolve(context, AppMotion.fast),
                  curve: AppMotion.curveFor(context, AppMotion.standard),
                  alignment: Alignment.topCenter,
                  child: working || status == UpdateStatus.paused
                      ? _ProgressBar(
                          controller: controller,
                          color: _statusForeground(context, tone),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  (IconData, String, _StatusTone) _visuals(UpdateStatus status) {
    return switch (status) {
      UpdateStatus.idle => (
          Icons.system_update_alt_rounded,
          'Not checked yet',
          _StatusTone.primary,
        ),
      UpdateStatus.checking => (
          Icons.cloud_sync_outlined,
          'Checking for updates',
          _StatusTone.primary,
        ),
      UpdateStatus.upToDate => (
          Icons.check_circle_rounded,
          'Up to date',
          _StatusTone.success,
        ),
      UpdateStatus.updateAvailable => (
          Icons.system_update_alt_rounded,
          'Update available',
          _StatusTone.primary,
        ),
      UpdateStatus.mandatory => (
          Icons.error_outline_rounded,
          'Mandatory update',
          _StatusTone.warning,
        ),
      UpdateStatus.downloading => (
          Icons.download_rounded,
          'Downloading',
          _StatusTone.primary,
        ),
      UpdateStatus.paused => (
          Icons.pause_circle_outline_rounded,
          'Download paused',
          _StatusTone.warning,
        ),
      UpdateStatus.verifying => (
          Icons.verified_rounded,
          'Verifying download',
          _StatusTone.primary,
        ),
      UpdateStatus.readyToInstall => (
          Icons.inventory_2_outlined,
          'Ready to install',
          _StatusTone.primary,
        ),
      UpdateStatus.installingHandoff => (
          Icons.handyman_outlined,
          'Continue in the installer',
          _StatusTone.primary,
        ),
      UpdateStatus.completed => (
          Icons.check_circle_rounded,
          'Installed',
          _StatusTone.success,
        ),
      UpdateStatus.failed => (
          Icons.error_rounded,
          'Update failed',
          _StatusTone.error,
        ),
      UpdateStatus.cancelled => (
          Icons.cancel_outlined,
          'Cancelled',
          _StatusTone.warning,
        ),
      UpdateStatus.offline => (
          Icons.cloud_off_rounded,
          'Offline',
          _StatusTone.warning,
        ),
      UpdateStatus.unsupported => (
          Icons.priority_high_rounded,
          'Unsupported',
          _StatusTone.warning,
        ),
      UpdateStatus.needsUserAction => (
          Icons.lock_outline_rounded,
          'Permission needed',
          _StatusTone.warning,
        ),
    };
  }
}

/// A tonal status icon. The adjacent headline carries the status as text, so
/// the icon is excluded from semantics and never encodes state by color alone.
class _StatusBadge extends StatelessWidget {
  final IconData icon;
  final _StatusTone tone;
  final bool active;

  const _StatusBadge({
    required this.icon,
    required this.tone,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    // Deliberately static: the progress indicator already communicates work,
    // so the icon never animates continuously or defeats reduced motion.
    final nexaTone = switch (tone) {
      _StatusTone.primary => NexaTone.primary,
      _StatusTone.success => NexaTone.primary,
      _StatusTone.warning => NexaTone.warm,
      _StatusTone.error => NexaTone.error,
    };
    return ExcludeSemantics(
      child: NexaExpressiveBadge(
        icon: icon,
        tone: nexaTone,
        active: active,
        size: AppDimens.iconTileLarge,
        iconSize: AppDimens.iconMedium,
        sides: 10,
      ),
    );
  }
}

/// CURRENT → LATEST figures. Every number is its own explicit style; no
/// inherited decoration can reach them.
class _VersionLine extends StatelessWidget {
  final UpdateController controller;
  final UpdateStatus status;

  const _VersionLine({required this.controller, required this.status});

  @override
  Widget build(BuildContext context) {
    final current = controller.currentVersion?.toString() ?? '—';
    final latest = controller.manifestVersionLabel;
    final showLatest = latest != null &&
        (status == UpdateStatus.updateAvailable ||
            status == UpdateStatus.mandatory ||
            status == UpdateStatus.downloading ||
            status == UpdateStatus.paused ||
            status == UpdateStatus.verifying ||
            status == UpdateStatus.readyToInstall ||
            status == UpdateStatus.installingHandoff ||
            status == UpdateStatus.needsUserAction ||
            status == UpdateStatus.cancelled ||
            status == UpdateStatus.failed ||
            status == UpdateStatus.upToDate ||
            status == UpdateStatus.completed);
    final highlightLatest =
        status != UpdateStatus.upToDate && status != UpdateStatus.completed;

    // A Wrap, not a Row: on a very narrow window (or a test's 1em-wide
    // glyph fallback font) the figures flow onto a second line instead of
    // overflowing.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: AppDimens.space12,
      runSpacing: AppDimens.space12,
      children: [
        _VersionFigure(
          label: 'CURRENT',
          value: current,
        ),
        if (showLatest)
          _VersionFigure(
            label: 'LATEST',
            value: latest,
            highlight: highlightLatest,
          ),
      ],
    );
  }
}

class _VersionFigure extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _VersionFigure({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = nexaToneColors(NexaTone.primary, scheme);
    final fill = highlight ? accent.container : scheme.surfaceContainerLow;
    final ink = highlight ? accent.content : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space16,
        vertical: AppDimens.space12,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppShape.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppTextStyle.expressiveCaption.copyWith(
              color: highlight
                  ? accent.content.withValues(alpha: 0.82)
                  : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppDimens.space2),
          Text(
            'v$value',
            style: AppTextStyle.metricValue.copyWith(
              fontSize: 42,
              height: 44 / 42,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// The progress bar with byte counts, used for download and pause states.
class _ProgressBar extends StatelessWidget {
  final UpdateController controller;
  final Color color;

  const _ProgressBar({required this.controller, required this.color});

  @override
  Widget build(BuildContext context) {
    final received = controller.receivedBytes;
    final total = controller.totalBytes;
    final downloading = controller.status == UpdateStatus.downloading;
    final paused = controller.status == UpdateStatus.paused;
    final inProgress = downloading && controller.progress > 0;

    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppDimens.radiusPill),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: controller.progress.clamp(0.0, 1.0)),
              duration: AppMotion.resolve(context, AppMotion.normal),
              curve: AppMotion.standard,
              builder: (context, value, _) => LinearProgressIndicator(
                // Determinate whenever a real fraction is known (including a
                // paused download — nothing is in flight, so an
                // indeterminate spinner would lie).
                value: inProgress || paused ? value : null,
                minHeight: 6,
                color: color,
                backgroundColor: color.withValues(alpha: 0.12),
              ),
            ),
          ),
          const SizedBox(height: AppDimens.space8),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _progressLabel(received, total, downloading),
                    style: NexaTypography.caption.copyWith(
                      color: AppColors.labelSecondaryFor(
                          Theme.of(context).brightness),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              if (downloading)
                Text(
                  '${(controller.progress.clamp(0.0, 1.0) * 100).round()}%',
                  style: NexaTypography.chipLabel.copyWith(
                    color:
                        AppColors.labelPrimaryFor(Theme.of(context).brightness),
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _progressLabel(int received, int? total, bool downloading) {
    if (controller.status == UpdateStatus.paused) {
      final at = total != null && total > 0
          ? '${_bytes(received)} of ${_bytes(total)}'
          : _bytes(received);
      return 'Paused at $at';
    }
    if (!downloading) return 'This usually takes a moment.';
    if (total != null) return '${_bytes(received)} of ${_bytes(total)}';
    return _bytes(received);
  }
}

/// The single action area: exactly one primary affordance per state plus,
/// where the flow needs it, one secondary affordance. Never two primaries.
class _ActionArea extends StatelessWidget {
  final UpdateController controller;
  final UpdateStatus status;

  const _ActionArea({required this.controller, required this.status});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._panels(context),
        ..._primaryAction(context),
        ..._secondaryActions(context),
      ],
    );
  }

  List<Widget> _panels(BuildContext context) {
    switch (status) {
      case UpdateStatus.failed:
        return [
          _Notice(
            tone: _NoticeTone.error,
            text: controller.errorMessage ??
                'The update could not be completed. Try again, or check the '
                    'release page.',
          ),
          const SizedBox(height: AppDimens.space12),
        ];
      case UpdateStatus.offline:
        return [
          const _Notice(
            tone: _NoticeTone.warning,
            text: 'NexaDrive could not reach the release server. Check the '
                'network connection and try again.',
          ),
          const SizedBox(height: AppDimens.space12),
        ];
      case UpdateStatus.unsupported:
        return [
          _Notice(
            tone: _NoticeTone.warning,
            text: controller.errorMessage ??
                'Updates are not supported on this platform or install type.',
          ),
          const SizedBox(height: AppDimens.space12),
        ];
      case UpdateStatus.needsUserAction:
        return [
          _Notice(
            tone: _NoticeTone.warning,
            text: controller.infoMessage ??
                'Android needs your permission to install this update from '
                    'NexaDrive. Grant "Install unknown apps" once in '
                    'Settings, then tap Install again.',
          ),
          const SizedBox(height: AppDimens.space12),
        ];
      case UpdateStatus.installingHandoff:
        return [
          _Notice(
            tone: _NoticeTone.info,
            text: controller.infoMessage ??
                'Follow the prompts, then come back to NexaDrive.',
          ),
          const SizedBox(height: AppDimens.space12),
        ];
      case UpdateStatus.readyToInstall:
        if (controller.installerKind == 'deb' &&
            controller.downloadedPath != null) {
          return [
            _Notice(
              tone: _NoticeTone.info,
              text: 'Install the package with your system package manager:\n'
                  'sudo dpkg -i ${controller.downloadedPath}',
            ),
            const SizedBox(height: AppDimens.space12),
          ];
        }
        if (controller.infoMessage != null) {
          return [
            _Notice(
              tone: _NoticeTone.info,
              text: controller.infoMessage!,
            ),
            const SizedBox(height: AppDimens.space12),
          ];
        }
        return const [];
      case UpdateStatus.updateAvailable:
      case UpdateStatus.mandatory:
        if (controller.selectedArtifact == null) {
          return [
            _Notice(
              tone: _NoticeTone.warning,
              text: 'No installer is published for this device yet '
                  '(${controller.archLabel ?? 'your system'}). Let the '
                  'developer know you need a build for this platform.',
            ),
            const SizedBox(height: AppDimens.space12),
          ];
        }
        // Unknown Linux layout: let the user pick the package kind.
        if (controller.resolvedPlatform == AppPlatform.linux &&
            controller.installationKind != null &&
            (controller.installationKind == InstallationKind.unknown ||
                controller.installationKind == InstallationKind.source)) {
          return [
            const _Notice(
              tone: _NoticeTone.warning,
              text: 'We could not tell how NexaDrive is installed here. '
                  'Choose your Linux package to continue.',
            ),
            const SizedBox(height: AppDimens.space8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => controller.chooseLinuxPackage('appimage'),
                    icon: const Icon(Icons.rocket_launch_rounded,
                        size: AppDimens.iconSmall),
                    label: const Text('AppImage'),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => controller.chooseLinuxPackage('deb'),
                    icon: const Icon(Icons.inventory_2_outlined,
                        size: AppDimens.iconSmall),
                    label: const Text('DEB'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.space12),
          ];
        }
        return const [];
      default:
        return const [];
    }
  }

  /// The one primary button for the state, or nothing while work is in
  /// flight (the progress surface takes over).
  List<Widget> _primaryAction(BuildContext context) {
    switch (status) {
      case UpdateStatus.idle:
      case UpdateStatus.upToDate:
      case UpdateStatus.completed:
        return [
          _PrimaryButton(
            onPressed: () => controller.checkForUpdates(manual: true),
            label: status == UpdateStatus.idle
                ? 'Check for updates'
                : 'Check again',
          ),
        ];
      case UpdateStatus.checking:
      case UpdateStatus.verifying:
      case UpdateStatus.downloading:
        return const [];
      case UpdateStatus.updateAvailable:
      case UpdateStatus.cancelled:
        return [
          _PrimaryButton(
            onPressed: controller.selectedArtifact == null
                ? null
                : controller.download,
            label: 'Download & install',
          ),
        ];
      case UpdateStatus.mandatory:
        return [
          _PrimaryButton(
            onPressed: controller.selectedArtifact == null
                ? null
                : controller.download,
            label: 'Download now',
          ),
        ];
      case UpdateStatus.paused:
        return [
          _PrimaryButton(
            onPressed: controller.resume,
            label: 'Resume download',
            icon: Icons.play_arrow_rounded,
          ),
        ];
      case UpdateStatus.readyToInstall:
        return [
          _PrimaryButton(
            onPressed: controller.install,
            label: _installLabel(),
          ),
        ];
      case UpdateStatus.installingHandoff:
        return [
          _PrimaryButton(
            onPressed: controller.reconcileAfterResume,
            label: 'I completed the install',
          ),
        ];
      case UpdateStatus.failed:
      case UpdateStatus.needsUserAction:
        // A verified installer already on disk means the download succeeded and
        // only the install step needs another try. Retrying the install avoids
        // re-downloading an artifact that is byte-for-byte what the manifest
        // promised.
        if (controller.downloadedPath != null) {
          return [
            _PrimaryButton(
              onPressed: controller.install,
              label: _installLabel(),
            ),
          ];
        }
        if (controller.selectedArtifact != null) {
          return [
            _PrimaryButton(
              onPressed: controller.retryDownload,
              label: 'Retry download',
            ),
          ];
        }
        return [
          _PrimaryButton(
            onPressed: () => controller.checkForUpdates(manual: true),
            label: 'Try again',
          ),
        ];
      case UpdateStatus.offline:
      case UpdateStatus.unsupported:
        return [
          _PrimaryButton(
            onPressed: () => controller.checkForUpdates(manual: true),
            label: 'Try again',
          ),
        ];
    }
  }

  List<Widget> _secondaryActions(BuildContext context) {
    final actions = <Widget>[];
    switch (status) {
      case UpdateStatus.needsUserAction:
        actions.add(const SizedBox(height: AppDimens.space8));
        actions.add(
          OutlinedButton.icon(
            onPressed: controller.requestInstallPermission,
            icon: const Icon(Icons.settings_rounded, size: AppDimens.iconSmall),
            label: const Text('Open install permission settings'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(AppDimens.touchTargetLarge),
            ),
          ),
        );
      case UpdateStatus.readyToInstall:
        if (controller.installerKind == 'deb' &&
            controller.downloadedPath != null) {
          actions.add(const SizedBox(height: AppDimens.space8));
          actions.add(
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: controller.openDebWithSystemInstaller,
                    icon: const Icon(Icons.open_in_new_rounded,
                        size: AppDimens.iconSmall),
                    label: const Text('Open package'),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy install command',
                  onPressed: () => Clipboard.setData(
                    ClipboardData(
                        text: 'sudo dpkg -i ${controller.downloadedPath}'),
                  ),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
          );
        }
      default:
        break;
    }
    return actions;
  }

  String _installLabel() {
    switch (controller.installerKind) {
      case 'apk':
      case 'installer':
        return 'Install now';
      case 'appimage':
        return 'Apply update';
      case 'zip':
      case 'portable':
        return 'Update portable app';
      default:
        return 'Finish install';
    }
  }
}

/// The one primary action button, shared by every state so the shape stays
/// pixel-identical everywhere. Exactly one instance is ever on screen.
class _PrimaryButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;

  const _PrimaryButton({
    required this.onPressed,
    required this.label,
    this.icon,
  });

  // No explicit textStyle: the filled-button theme already carries the
  // design-system button style and keeps the platform font family.
  static final ButtonStyle _style = FilledButton.styleFrom(
    minimumSize: const Size.fromHeight(AppDimens.touchTargetLarge),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDimens.radiusPill),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (icon == null) {
      return FilledButton(
        onPressed: onPressed,
        style: _style,
        child: Text(label),
      );
    }
    return FilledButton.icon(
      onPressed: onPressed,
      style: _style,
      icon: Icon(icon, size: AppDimens.iconSmall),
      label: Text(label),
    );
  }
}

/// The tonal notice used for errors, explanations and hand-off guidance.
enum _NoticeTone { info, warning, error }

class _Notice extends StatelessWidget {
  final _NoticeTone tone;
  final String text;

  const _Notice({required this.tone, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (NexaTone nexaTone, IconData icon) = switch (tone) {
      _NoticeTone.info => (
          NexaTone.secondary,
          Icons.info_outline_rounded,
        ),
      _NoticeTone.warning => (
          NexaTone.warm,
          Icons.warning_amber_rounded,
        ),
      _NoticeTone.error => (
          NexaTone.error,
          Icons.error_outline_rounded,
        ),
    };
    return Container(
      padding: const EdgeInsets.all(AppDimens.space12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppShape.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaExpressiveBadge(
            icon: icon,
            tone: nexaTone,
            active: tone != _NoticeTone.info,
            size: AppDimens.iconTile,
            iconSize: 20,
            sides: 10,
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Text(
              text,
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onSurface,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Honest supporting information shown before the first release check.
class _AboutUpdates extends StatelessWidget {
  final UpdateController controller;

  const _AboutUpdates({required this.controller});

  @override
  Widget build(BuildContext context) {
    final hasLastCheck = controller.lastCheck != null;
    return NexaGroupedSurface(
      header: 'Update checks',
      children: [
        const _InfoRow(
          icon: Icons.verified_rounded,
          tone: NexaTone.primary,
          active: true,
          title: 'Verified downloads',
          description:
              'Every update is checked for size and SHA-256 before it can '
              'install.',
        ),
        const _InfoRow(
          icon: Icons.autorenew_rounded,
          title: 'Automatic checks',
          description: 'NexaDrive checks once a day when the app opens.',
        ),
        const _InfoRow(
          icon: Icons.public_rounded,
          title: 'Release source',
          description: 'Updates are fetched from GitHub Releases.',
        ),
        if (hasLastCheck)
          _InfoRow(
            icon: Icons.schedule_rounded,
            title: 'Last checked',
            description: controller.lastCheckLabel,
          ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final NexaTone tone;
  final bool active;

  const _InfoRow({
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
            sides: 10,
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

/// Release details as joined definition rows.
class _ReleaseDetails extends StatelessWidget {
  final UpdateController controller;

  const _ReleaseDetails({required this.controller});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final manifest = controller.manifest!;
    final size = controller.selectedArtifact?.size;
    final date = manifest.releaseDate.toLocal();
    final rows = <Widget>[
      _DefinitionRow(label: 'Version', value: manifest.version.toString()),
      _DefinitionRow(
        label: 'Channel',
        value: manifest.prerelease ? 'Pre-release' : 'Stable release',
      ),
      _DefinitionRow(label: 'Published', value: _dateLabel(date)),
      if (size != null)
        _DefinitionRow(label: 'Download size', value: _bytes(size)),
      if (manifest.minimumSupportedVersion != null)
        _DefinitionRow(
          label: 'Minimum supported',
          value: manifest.minimumSupportedVersion!.toString(),
        ),
      if (manifest.minimumServerVersion != null)
        _DefinitionRow(
          label: 'Minimum server',
          value: manifest.minimumServerVersion!.toString(),
          valueColor:
              controller.serverIncompatibleWithManifest ? scheme.error : null,
        ),
      if (controller.lastCheck != null)
        _DefinitionRow(
          label: 'Last checked',
          value: controller.lastCheckLabel,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NexaGroupedSurface(
          header: 'Release details',
          children: rows,
        ),
        if (controller.serverIncompatibleWithManifest) ...[
          const SizedBox(height: AppDimens.space12),
          const _Notice(
            tone: _NoticeTone.error,
            text: 'The connected server is older than this release requires. '
                'Update the server first, then install this version of the app.',
          ),
        ],
      ],
    );
  }
}

/// Structured release notes: section label + plain-text bullets.
class _ReleaseNotes extends StatelessWidget {
  final UpdateController controller;

  const _ReleaseNotes({required this.controller});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sections = controller.manifest!.releaseNotes.sections;

    return NexaGroupedSurface(
      header: 'What\u2019s new',
      children: [
        Padding(
          padding: const EdgeInsets.all(AppDimens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final entry in sections.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(
                    top: AppDimens.space8,
                    bottom: AppDimens.space6,
                  ),
                  child: Text(
                    entry.key,
                    style: AppTextStyle.expressiveCaption.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ),
                for (final item in entry.value)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppDimens.space4,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 7),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: scheme.primary.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppDimens.space12),
                        Expanded(
                          child: Text(
                            item,
                            style: AppTextStyle.bodyMedium.copyWith(
                              color: scheme.onSurface,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// label/value row with independent text wrapping, so a long value can never
/// collide with its label on a narrow window.
class _DefinitionRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _DefinitionRow({
    required this.label,
    required this.value,
    this.valueColor,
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
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            flex: 6,
            child: Text(
              value,
              style: AppTextStyle.expressiveRow.copyWith(
                color: valueColor ?? scheme.onSurface,
                fontSize: 14,
                height: 19 / 14,
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

String _dateLabel(DateTime date) {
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
  final local = date.toLocal();
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

String _bytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}
