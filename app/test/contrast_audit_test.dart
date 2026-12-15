import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/core/design/app_colors.dart';

/// WCAG 2.1 contrast audit of the colour tokens actually used by the UI.
///
/// Screens resolve text and icons through these roles. This test checks every
/// text role on the surfaces it can appear on, and every non-text role at the
/// 3:1 graphics threshold, in light, dark and high-contrast schemes.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void _expectText(Color fg, Color bg, String label) {
  final ratio = _contrast(fg, bg);
  expect(
    ratio,
    greaterThanOrEqualTo(4.5),
    reason: '$label contrast ${ratio.toStringAsFixed(2)} '
        '(${fg.toARGB32().toRadixString(16)} on '
        '${bg.toARGB32().toRadixString(16)})',
  );
}

void _expectGraphics(Color fg, Color bg, String label) {
  final ratio = _contrast(fg, bg);
  expect(
    ratio,
    greaterThanOrEqualTo(3.0),
    reason: '$label contrast ${ratio.toStringAsFixed(2)}',
  );
}

void main() {
  final schemes = <String, ColorScheme>{
    'light': AppColors.scheme(Brightness.light),
    'dark': AppColors.scheme(Brightness.dark),
    'light high-contrast': AppColors.highContrast(Brightness.light),
    'dark high-contrast': AppColors.highContrast(Brightness.dark),
  };

  group('text roles meet 4.5:1 on their surfaces', () {
    for (final entry in schemes.entries) {
      final name = entry.key;
      final s = entry.value;
      final surfaces = <String, Color>{
        'surface': s.surface,
        'surfaceContainerLow': s.surfaceContainerLow,
        'surfaceContainer': s.surfaceContainer,
        'surfaceContainerHigh': s.surfaceContainerHigh,
        'surfaceContainerHighest': s.surfaceContainerHighest,
      };

      test(name, () {
        for (final surface in surfaces.entries) {
          _expectText(
              s.onSurface, surface.value, '$name onSurface/${surface.key}');
          _expectText(s.onSurfaceVariant, surface.value,
              '$name onSurfaceVariant/${surface.key}');
        }
        _expectText(s.primary, s.surface, '$name primary/surface');
        _expectText(s.primary, s.surfaceContainerLow,
            '$name primary/surfaceContainerLow');
        _expectText(s.primary, s.surfaceContainerHigh,
            '$name primary/surfaceContainerHigh');
        _expectText(s.onPrimary, s.primary, '$name onPrimary/primary');
        _expectText(s.onPrimaryContainer, s.primaryContainer,
            '$name onPrimaryContainer/primaryContainer');
        _expectText(s.onSecondaryContainer, s.secondaryContainer,
            '$name onSecondaryContainer/secondaryContainer');
        _expectText(s.tertiary, s.surface, '$name tertiary/surface');
        _expectText(s.onTertiaryContainer, s.tertiaryContainer,
            '$name onTertiaryContainer/tertiaryContainer');
        _expectText(s.error, s.surface, '$name error/surface');
        _expectText(
            s.error, s.surfaceContainerLow, '$name error/surfaceContainerLow');
        _expectText(s.onError, s.error, '$name onError/error');
        _expectText(s.onErrorContainer, s.errorContainer,
            '$name onErrorContainer/errorContainer');
      });
    }
  });

  group('status tones meet 4.5:1 text contrast', () {
    for (final brightness in Brightness.values) {
      final name = brightness.name;
      final scheme = AppColors.scheme(brightness);
      final surfaces = [scheme.surface, scheme.surfaceContainerLow];

      test(name, () {
        for (final surface in surfaces) {
          _expectText(AppColors.successFor(brightness), surface,
              '$name success/surface');
          _expectText(AppColors.warningFor(brightness), surface,
              '$name warning/surface');
          _expectText(AppColors.errorFor(brightness), surface,
              '$name error tone/surface');
          _expectText(
              AppColors.infoFor(brightness), surface, '$name info/surface');
        }
        _expectText(
            AppColors.onSuccessContainerFor(brightness),
            AppColors.successContainerFor(brightness),
            '$name success container');
        _expectText(
            AppColors.onWarningContainerFor(brightness),
            AppColors.warningContainerFor(brightness),
            '$name warning container');
        _expectText(AppColors.onErrorContainerFor(brightness),
            AppColors.errorContainerFor(brightness), '$name error container');
        _expectText(AppColors.onInfoContainerFor(brightness),
            AppColors.infoContainerFor(brightness), '$name info container');
      });
    }
  });

  group('supporting ink aliases meet 4.5:1', () {
    for (final brightness in Brightness.values) {
      test(brightness.name, () {
        final scheme = AppColors.scheme(brightness);
        _expectText(AppColors.textPrimaryFor(brightness), scheme.surface,
            '${brightness.name} textPrimary/surface');
        _expectText(AppColors.textSecondaryFor(brightness), scheme.surface,
            '${brightness.name} textSecondary/surface');
        _expectText(AppColors.textTertiaryFor(brightness), scheme.surface,
            '${brightness.name} textTertiary/surface');
        _expectText(
            AppColors.textTertiaryFor(brightness),
            scheme.surfaceContainerLow,
            '${brightness.name} textTertiary/containerLow');
      });
    }
  });

  group('non-text roles meet 3:1 graphics contrast', () {
    for (final entry in schemes.entries) {
      test(entry.key, () {
        final s = entry.value;
        _expectGraphics(s.primary, s.surface, '${entry.key} primary/surface');
        _expectGraphics(s.error, s.surface, '${entry.key} error/surface');
        _expectGraphics(s.outline, s.surface, '${entry.key} outline/surface');
      });
    }
  });

  group('file-format glyph colours stay legible on tiles', () {
    test('light', () {
      final bg = AppColors.lightScheme.surfaceContainerLow;
      final colours = <String, Color>{
        'pdf': AppColors.filePdfLight,
        'archive': AppColors.fileArchiveLight,
        'word': AppColors.fileWordLight,
        'sheet': AppColors.fileSheetLight,
        'slides': AppColors.fileSlidesLight,
        'text': AppColors.fileTextLight,
        'code': AppColors.fileCodeLight,
        'audio': AppColors.fileAudioLight,
        'video': AppColors.fileVideoLight,
        'image': AppColors.fileImageLight,
        'folderOchre': AppColors.folderOchreLight,
        'folderSage': AppColors.folderSageLight,
      };
      colours.forEach((name, colour) {
        _expectGraphics(colour, bg, 'light $name glyph');
      });
    });

    test('dark', () {
      final bg = AppColors.darkScheme.surfaceContainerLow;
      final colours = <String, Color>{
        'pdf': AppColors.filePdfDark,
        'archive': AppColors.fileArchiveDark,
        'word': AppColors.fileWordDark,
        'sheet': AppColors.fileSheetDark,
        'slides': AppColors.fileSlidesDark,
        'text': AppColors.fileTextDark,
        'code': AppColors.fileCodeDark,
        'audio': AppColors.fileAudioDark,
        'video': AppColors.fileVideoDark,
        'image': AppColors.fileImageDark,
        'folderOchre': AppColors.folderOchreDark,
        'folderSage': AppColors.folderSageDark,
      };
      colours.forEach((name, colour) {
        _expectGraphics(colour, bg, 'dark $name glyph');
      });
    });
  });
}
