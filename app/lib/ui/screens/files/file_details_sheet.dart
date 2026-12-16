import 'package:flutter/material.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/file_kind.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_file_glyph.dart';
import '../../widgets/nexa_surface.dart';

/// Material 3 details sheet — path, kind, size and modified time in the same
/// grouped-card language as the properties sheet.
class FileDetailsSheet extends StatelessWidget {
  final FileEntry file;
  final Api api;
  const FileDetailsSheet({super.key, required this.file, required this.api});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = file.category;
    final kind = FileKind.label(category);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppDimens.pageMargin,
          AppDimens.space16,
          AppDimens.pageMargin,
          AppDimens.space16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: AppDimens.iconTileLarge,
                  height: AppDimens.iconTileLarge,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius:
                        BorderRadius.circular(AppDimens.radiusStandard),
                  ),
                  child: Center(
                    child: file.isFolder
                        ? const NexaFileGlyph.folder(size: 32)
                        : NexaFileGlyph(
                            name: file.name,
                            type: file.type,
                            size: 32,
                          ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.titleMedium.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space2),
                      Text(
                        kind,
                        style: AppTextStyle.labelSmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.maybePop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.space12),
            SizedBox(
              width: double.infinity,
              child: NexaSurface(
                level: NexaSurfaceLevel.grouped,
                radius: AppDimens.radiusCard,
                padding: const EdgeInsets.all(AppDimens.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Location',
                      style: AppTextStyle.labelMedium.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppDimens.space8),
                    SelectableText(
                      file.path,
                      style: AppTextStyle.bodyMedium.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppDimens.space20),
            Padding(
              padding: const EdgeInsets.only(
                left: AppDimens.space4,
                bottom: AppDimens.space8,
              ),
              child: Text(
                'Details',
                style: AppTextStyle.labelMedium.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            NexaSurface(
              level: NexaSurfaceLevel.grouped,
              radius: AppDimens.radiusCard,
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimens.space16,
                vertical: AppDimens.space8,
              ),
              child: Column(
                children: [
                  _InfoRow(label: 'Type', value: kind),
                  if (file.size != null) ...[
                    Divider(color: scheme.outlineVariant),
                    _InfoRow(label: 'Size', value: Format.bytes(file.size!)),
                  ],
                  if (file.modified != null) ...[
                    Divider(color: scheme.outlineVariant),
                    _InfoRow(
                      label: 'Modified',
                      value: Format.shortDateTime(file.modified!.toLocal()),
                    ),
                  ],
                  if (file.offlineAvailable == true) ...[
                    Divider(color: scheme.outlineVariant),
                    const _InfoRow(
                      label: 'Offline',
                      value: 'Available on this device',
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppDimens.space16),
          ],
        ),
      ),
    );
  }
}

/// Label/value pair used in the details sheet.
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDimens.space6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: AppDimens.touchTarget * 2,
            child: Text(
              label,
              style: AppTextStyle.labelMedium.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTextStyle.bodyMedium.copyWith(color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}
