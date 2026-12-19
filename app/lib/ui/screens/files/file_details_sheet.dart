import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/file_kind.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/image_pipeline.dart';
import '../../widgets/nexa_components.dart';

/// File details sheet — a document-oriented information surface with real
/// preview (when available), identity, location and metadata.
class FileDetailsSheet extends StatefulWidget {
  final FileEntry file;
  final Api api;
  const FileDetailsSheet({super.key, required this.file, required this.api});

  @override
  State<FileDetailsSheet> createState() => _FileDetailsSheetState();
}

class _FileDetailsSheetState extends State<FileDetailsSheet> {
  static const int _maxThumbBytes = 4 * 1024 * 1024;
  late final ImageRepository _images = ImageRepository(widget.api);
  Uint8List? _thumb;

  bool get _canPreview =>
      widget.file.category == Category.image ||
      widget.file.category == Category.video;

  @override
  void initState() {
    super.initState();
    if (_canPreview) _loadThumb();
  }

  Future<void> _loadThumb() async {
    try {
      final key = ImageRepository.keyFor(
        widget.file.toJson(),
        namespace: widget.api.session.cacheNamespace,
        rendition: ImageRendition.thumbnail,
      );
      final data = await _images.thumbnail(key);
      if (!mounted) return;
      if (data.bytes.length <= _maxThumbBytes) {
        setState(() => _thumb = data.bytes);
      }
    } catch (_) {
      // A missing preview must never break the information sheet.
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final file = widget.file;
    final kind = FileKind.label(file.category);
    final metadata = <NexaStatusFact>[
      NexaStatusFact(
        icon: file.isFolder ? Icons.folder_outlined : Icons.category_outlined,
        label: 'Type',
        value: kind,
      ),
      if (!file.isFolder && file.size != null)
        NexaStatusFact(
          icon: Icons.data_usage_rounded,
          label: 'Size',
          value: Format.bytes(file.size!),
        ),
      if (file.modified != null)
        NexaStatusFact(
          icon: Icons.schedule_rounded,
          label: 'Modified',
          value: Format.shortDateTime(file.modified!.toLocal()),
        ),
      if (file.offlineAvailable == true)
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
              title: file.isFolder ? 'Folder details' : 'File details',
              subtitle: kind,
              icon: file.isFolder
                  ? Icons.folder_open_rounded
                  : Icons.description_outlined,
              onClose: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: AppDimens.space12),
            NexaDocumentSurface(
              title: file.name,
              subtitle: kind,
              tone: file.isFolder ? NexaTone.warm : NexaTone.secondary,
              icon: file.isFolder
                  ? Icons.folder_rounded
                  : Icons.insert_drive_file_outlined,
              preview: _thumb != null
                  ? Image.memory(
                      _thumb!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      semanticLabel: 'Preview of ${file.name}',
                    )
                  : file.isFolder
                      ? const ColoredBox(
                          color: Colors.transparent,
                          child: Center(child: NexaFileGlyph.folder(size: 52)),
                        )
                      : ColoredBox(
                          color: scheme.surfaceContainerLow,
                          child: Center(
                            child: NexaFileGlyph(
                              name: file.name,
                              type: file.type,
                              size: 48,
                            ),
                          ),
                        ),
              badge: NexaTonalPill(
                kind,
                tone: file.isFolder ? NexaTone.warm : NexaTone.secondary,
              ),
              metadata: metadata,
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
                      file.path,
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
