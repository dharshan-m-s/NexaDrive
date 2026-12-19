import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/file_kind.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../widgets/nexa_components.dart';

/// Properties sheet — document identity, location, metadata and a copy-path
/// action on the shared NexaDrive document surface.
class FilePropertiesSheet extends StatefulWidget {
  final FileEntry entry;
  final Api api;
  const FilePropertiesSheet({
    super.key,
    required this.entry,
    required this.api,
  });

  @override
  State<FilePropertiesSheet> createState() => _FilePropertiesSheetState();
}

class _FilePropertiesSheetState extends State<FilePropertiesSheet> {
  Future<void> _copyPath() async {
    await Clipboard.setData(ClipboardData(text: widget.entry.path));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text('Path copied')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = widget.entry;
    final kind = FileKind.label(entry.category);
    final isFolder = entry.category == Category.folder;
    final metadata = <NexaStatusFact>[
      NexaStatusFact(
        icon: isFolder ? Icons.folder_outlined : Icons.category_outlined,
        label: 'Type',
        value: kind,
      ),
      if (!isFolder && entry.size != null)
        NexaStatusFact(
          icon: Icons.data_usage_rounded,
          label: 'Size',
          value: Format.bytes(entry.size!),
        ),
      if (entry.modified != null)
        NexaStatusFact(
          icon: Icons.schedule_rounded,
          label: 'Modified',
          value: Format.shortDateTime(entry.modified!.toLocal()),
        ),
      if (entry.offlineAvailable == true)
        const NexaStatusFact(
          icon: Icons.offline_pin_rounded,
          label: 'Offline',
          value: 'Available on this device',
        ),
    ];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppDimens.pageMargin,
          AppDimens.space16,
          AppDimens.pageMargin,
          AppDimens.space24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: isFolder ? 'Folder properties' : 'File properties',
              subtitle: kind,
              icon: isFolder
                  ? Icons.folder_open_rounded
                  : Icons.info_outline_rounded,
              onClose: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: AppDimens.space12),
            NexaDocumentSurface(
              title: entry.name,
              subtitle: entry.path,
              tone: isFolder ? NexaTone.warm : NexaTone.secondary,
              icon: isFolder
                  ? Icons.folder_rounded
                  : Icons.insert_drive_file_outlined,
              preview: isFolder
                  ? const ColoredBox(
                      color: Colors.transparent,
                      child: Center(child: NexaFileGlyph.folder(size: 52)),
                    )
                  : ColoredBox(
                      color: scheme.surfaceContainerLow,
                      child: Center(
                        child: NexaFileGlyph(
                          name: entry.name,
                          type: entry.type,
                          size: 48,
                        ),
                      ),
                    ),
              badge: NexaTonalPill(
                kind,
                tone: isFolder ? NexaTone.warm : NexaTone.secondary,
              ),
              metadata: metadata,
              actions: [
                NexaActionButton(
                  variant: NexaActionVariant.tonal,
                  icon: Icons.content_copy_rounded,
                  label: 'Copy path',
                  onPressed: _copyPath,
                ),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'LOCATION',
                    style: AppTextStyle.expressiveCaption.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppDimens.space8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppDimens.space12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(AppShape.group),
                    ),
                    child: SelectableText(
                      entry.path,
                      style: AppTextStyle.bodySmall.copyWith(
                        color: scheme.onSurface,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
