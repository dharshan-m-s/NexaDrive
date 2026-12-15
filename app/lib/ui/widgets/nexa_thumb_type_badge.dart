import 'package:flutter/material.dart';

import '../../core/models/file_entry.dart';
import '../../core/utils/file_kind.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_typography.dart';

/// Small overlay on a tile's preview artwork that marks the media kind.
///
/// Videos get a play icon; document kinds show their format mark (PDF, DOC,
/// TXT, …) so the type is readable without the file extension. Images get no
/// badge: the photograph itself already says what it is, and an "IMG" chip
/// would only cover the picture. Rendered only when a preview replaced the
/// type glyph.
class NexaThumbTypeBadge extends StatelessWidget {
  final FileEntry entry;

  const NexaThumbTypeBadge({super.key, required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = FileKind.category(name: entry.name, type: entry.type);
    final format = FileKind.formatOf(entry.name, type: entry.type);
    final tint = FileKind.formatTint(format, scheme.brightness);

    if (category == Category.image) {
      return const SizedBox.shrink();
    }

    if (category == Category.video) {
      return Semantics(
        label: FileKind.label(category),
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.play_arrow_rounded,
            size: 14,
            color: tint,
          ),
        ),
      );
    }

    final mark = FileKind.formatMark(format, entry.name);
    if (mark.isEmpty) {
      return const SizedBox.shrink();
    }
    return Semantics(
      label: FileKind.label(category),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space4,
          vertical: AppDimens.space1,
        ),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppDimens.radiusSmall),
        ),
        child: Text(
          mark,
          style: AppTextStyle.caption.copyWith(color: tint),
        ),
      ),
    );
  }
}
