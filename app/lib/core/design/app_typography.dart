import 'package:flutter/material.dart';

/// NexaDrive typography — Google Sans Flex variable, Solar Grove.
///
/// One family carries the whole hierarchy. Google Sans Flex exposes five
/// variable axes, and each voice uses them deliberately:
///
/// * `wght` — weight (1–1000)
/// * `wdth` — width (25–151)
/// * `ROND` — roundedness (0–100)
/// * `opsz` — optical size (1–144)
/// * `slnt` — slant (-10–0)
///
/// Display and hero text is wide, rounded and heavy; metrics are condensed,
/// heavy and tabular; body copy stays neutral and comfortable. The font is
/// bundled locally from `assets/fonts/GoogleSansFlex-Variable.ttf` under the
/// SIL Open Font License 1.1; nothing is downloaded at runtime.
abstract final class AppTextStyle {
  static const String fontFamily = 'GoogleSansFlex';

  // ------------------------------------------- Material 3 Expressive voices
  /// The main page title: wide, rounded, heavy (34–38 sp, wght 820).
  static const TextStyle expressiveTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 36,
    height: 40 / 36,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.9,
    fontVariations: <FontVariation>[
      FontVariation('wght', 820),
      FontVariation('wdth', 120),
      FontVariation('ROND', 100),
      FontVariation('opsz', 72),
    ],
  );

  /// The one metric a screen is about: condensed, heavy, tabular.
  static const TextStyle expressiveMetric = TextStyle(
    fontFamily: fontFamily,
    fontSize: 68,
    height: 70 / 68,
    fontWeight: FontWeight.w800,
    letterSpacing: -2.0,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    fontVariations: <FontVariation>[
      FontVariation('wght', 850),
      FontVariation('wdth', 78),
      FontVariation('ROND', 50),
      FontVariation('opsz', 144),
    ],
  );

  /// A section heading that carries its own weight (22–26 sp, wght 760).
  static const TextStyle groupTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 24,
    height: 29 / 24,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    fontVariations: <FontVariation>[
      FontVariation('wght', 760),
      FontVariation('wdth', 104),
      FontVariation('ROND', 80),
      FontVariation('opsz', 48),
    ],
  );

  /// A feature card title (22–28 sp, wght 760).
  static const TextStyle featureTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 24,
    height: 29 / 24,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    fontVariations: <FontVariation>[
      FontVariation('wght', 760),
      FontVariation('wdth', 104),
      FontVariation('ROND', 80),
      FontVariation('opsz', 48),
    ],
  );

  /// A small bold caption over a value, in capitals (10–12 sp, wght 650).
  static const TextStyle expressiveCaption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 11,
    height: 15 / 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 650),
      FontVariation('wdth', 104),
      FontVariation('ROND', 40),
      FontVariation('opsz', 14),
    ],
  );

  /// Live state line: a slanted, non-rounded voice for "connected", "2 active
  /// transfers" and page subtitles. It reads as something happening now, not
  /// as a label or a number.
  static const TextStyle live = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13.5,
    height: 19 / 13.5,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 620),
      FontVariation('wdth', 100),
      FontVariation('ROND', 0),
      FontVariation('slnt', -8),
      FontVariation('opsz', 16),
    ],
  );

  /// The row title of a grouped list (15–17 sp, wght 680).
  static const TextStyle expressiveRow = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 21 / 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 680),
      FontVariation('wdth', 100),
      FontVariation('ROND', 40),
      FontVariation('opsz', 24),
    ],
  );

  // ------------------------------------------------------- display / hero
  /// Editorial display type. Large text is tightened; small text stays open.
  static const TextStyle display = TextStyle(
    fontFamily: fontFamily,
    fontSize: 44,
    height: 47 / 44,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.3,
    fontVariations: <FontVariation>[
      FontVariation('wght', 820),
      FontVariation('wdth', 122),
      FontVariation('ROND', 100),
      FontVariation('opsz', 96),
    ],
  );

  static const TextStyle largeTitle = display;

  /// Hero heading (36–44 sp, wght 800).
  static const TextStyle heroTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 38,
    height: 42 / 38,
    fontWeight: FontWeight.w800,
    letterSpacing: -1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 800),
      FontVariation('wdth', 112),
      FontVariation('ROND', 100),
      FontVariation('opsz', 84),
    ],
  );

  /// Storage / metric figures.
  static const TextStyle metricValue = TextStyle(
    fontFamily: fontFamily,
    fontSize: 58,
    height: 60 / 58,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.8,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    fontVariations: <FontVariation>[
      FontVariation('wght', 850),
      FontVariation('wdth', 78),
      FontVariation('ROND', 50),
      FontVariation('opsz', 144),
    ],
  );

  static const TextStyle statValue = TextStyle(
    fontFamily: fontFamily,
    fontSize: 30,
    height: 34 / 30,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    fontVariations: <FontVariation>[
      FontVariation('wght', 760),
      FontVariation('wdth', 90),
      FontVariation('ROND', 60),
      FontVariation('opsz', 72),
    ],
  );

  /// Tabular figures for storage, percentages and progress values.
  static const TextStyle numeric = TextStyle(
    fontFamily: fontFamily,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    fontVariations: <FontVariation>[
      FontVariation('wght', 600),
      FontVariation('wdth', 96),
      FontVariation('ROND', 40),
      FontVariation('opsz', 24),
    ],
  );

  // -------------------------------------------------------------- titles
  static const TextStyle title1 = TextStyle(
    fontFamily: fontFamily,
    fontSize: 32,
    height: 37 / 32,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.8,
    fontVariations: <FontVariation>[
      FontVariation('wght', 800),
      FontVariation('wdth', 110),
      FontVariation('ROND', 90),
      FontVariation('opsz', 64),
    ],
  );

  static const TextStyle title2 = TextStyle(
    fontFamily: fontFamily,
    fontSize: 26,
    height: 31 / 26,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    fontVariations: <FontVariation>[
      FontVariation('wght', 760),
      FontVariation('wdth', 106),
      FontVariation('ROND', 80),
      FontVariation('opsz', 48),
    ],
  );

  static const TextStyle title3 = TextStyle(
    fontFamily: fontFamily,
    fontSize: 22,
    height: 27 / 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.25,
    fontVariations: <FontVariation>[
      FontVariation('wght', 740),
      FontVariation('wdth', 104),
      FontVariation('ROND', 70),
      FontVariation('opsz', 40),
    ],
  );

  /// The strongest text inside a row or section.
  static const TextStyle headline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 680),
      FontVariation('wdth', 100),
      FontVariation('ROND', 40),
      FontVariation('opsz', 24),
    ],
  );

  /// Uppercase overline. Widgets apply the uppercase transform.
  static const TextStyle sectionHeader = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 650),
      FontVariation('wdth', 104),
      FontVariation('ROND', 40),
      FontVariation('opsz', 14),
    ],
  );

  static const TextStyle listHeader = sectionHeader;
  static const TextStyle rowTitle = headline;
  static const TextStyle rowSubtitle = subheadline;

  // --------------------------------------------------------------- body
  static const TextStyle body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14.5,
    height: 21 / 14.5,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 450),
      FontVariation('wdth', 100),
      FontVariation('ROND', 20),
      FontVariation('opsz', 16),
    ],
  );

  static const TextStyle bodyEmphasized = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14.5,
    height: 21 / 14.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 640),
      FontVariation('wdth', 100),
      FontVariation('ROND', 30),
      FontVariation('opsz', 16),
    ],
  );

  static const TextStyle callout = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
    fontVariations: <FontVariation>[
      FontVariation('wght', 640),
      FontVariation('wdth', 100),
      FontVariation('ROND', 30),
      FontVariation('opsz', 16),
    ],
  );

  /// Secondary metadata. Never competes with [rowTitle].
  static const TextStyle subheadline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 450),
      FontVariation('wdth', 100),
      FontVariation('ROND', 20),
      FontVariation('opsz', 14),
    ],
  );

  static const TextStyle footnote = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    height: 17 / 12,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 450),
      FontVariation('wdth', 100),
      FontVariation('ROND', 20),
      FontVariation('opsz', 14),
    ],
  );

  static const TextStyle caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 11,
    height: 15 / 11,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    fontVariations: <FontVariation>[
      FontVariation('wght', 560),
      FontVariation('wdth', 100),
      FontVariation('ROND', 30),
      FontVariation('opsz', 12),
    ],
  );

  static const TextStyle caption1 = caption;
  static const TextStyle caption2 = caption;
  static const TextStyle micro = caption;

  // ------------------------------------------------------------------ code
  static const TextStyle code = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: <String>[
      'Roboto Mono',
      'SF Mono',
      'Menlo',
      'DejaVu Sans Mono',
      'Consolas',
    ],
    fontSize: 13,
    height: 1.5,
    fontWeight: FontWeight.w400,
  );

  static const TextStyle codeSmall = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: <String>[
      'Roboto Mono',
      'SF Mono',
      'Menlo',
      'DejaVu Sans Mono',
      'Consolas',
    ],
    fontSize: 12,
    height: 1.45,
    fontWeight: FontWeight.w400,
  );

  /// Bottom navigation label. Small and clear, aligned under its icon.
  static const TextStyle navLabel = TextStyle(
    fontFamily: fontFamily,
    fontSize: 11.5,
    height: 15 / 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 640),
      FontVariation('wdth', 100),
      FontVariation('ROND', 40),
      FontVariation('opsz', 14),
    ],
  );

  /// Filter / status chip label.
  static const TextStyle chipLabel = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12.5,
    height: 16 / 12.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
    fontVariations: <FontVariation>[
      FontVariation('wght', 640),
      FontVariation('wdth', 100),
      FontVariation('ROND', 40),
      FontVariation('opsz', 14),
    ],
  );

  // --------------------------------------------------------------- buttons
  static const TextStyle button = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    height: 20 / 15,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.05,
    fontVariations: <FontVariation>[
      FontVariation('wght', 680),
      FontVariation('wdth', 102),
      FontVariation('ROND', 50),
      FontVariation('opsz', 18),
    ],
  );

  static const TextStyle buttonSmall = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12.5,
    height: 16 / 12.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.15,
    fontVariations: <FontVariation>[
      FontVariation('wght', 650),
      FontVariation('wdth', 100),
      FontVariation('ROND', 40),
      FontVariation('opsz', 14),
    ],
  );

  // --------------------------------------------------- Material role aliases
  static const TextStyle pageTitle = title1;
  static const TextStyle headlineSmall = title3;
  static const TextStyle titleLarge = title3;
  static const TextStyle titleMedium = headline;
  static const TextStyle titleSmall = callout;
  static const TextStyle bodyLarge = body;
  static const TextStyle bodyMedium = subheadline;
  static const TextStyle bodySmall = footnote;
  static const TextStyle labelLarge = button;
  static const TextStyle labelMedium = chipLabel;
  static const TextStyle labelSmall = caption;

  // -------------------------------------------------------------- dialogs
  static const TextStyle dialogTitle = title2;

  // --------------------------------------------------------------- helpers
  static TextStyle withColor(Color color, [TextStyle? base]) =>
      (base ?? rowTitle).copyWith(color: color);

  /// [style] merged over the ambient default style, keeping the bundled font.
  static TextStyle resolve(BuildContext context, TextStyle style) =>
      DefaultTextStyle.of(context).style.merge(style);
}

/// Compatibility aliases over [AppTextStyle].
abstract final class NexaTextStyle {
  static const TextStyle largeTitle = AppTextStyle.largeTitle;
  static const TextStyle display = AppTextStyle.display;
  static const TextStyle title1 = AppTextStyle.title1;
  static const TextStyle title2 = AppTextStyle.title2;
  static const TextStyle title3 = AppTextStyle.title3;
  static const TextStyle headline = AppTextStyle.headline;
  static const TextStyle body = AppTextStyle.body;
  static const TextStyle bodyEmphasized = AppTextStyle.bodyEmphasized;
  static const TextStyle callout = AppTextStyle.callout;
  static const TextStyle subheadline = AppTextStyle.subheadline;
  static const TextStyle footnote = AppTextStyle.footnote;
  static const TextStyle caption1 = AppTextStyle.caption1;
  static const TextStyle caption2 = AppTextStyle.caption2;
  static const TextStyle pageTitle = AppTextStyle.pageTitle;
  static const TextStyle sectionHeader = AppTextStyle.sectionHeader;
  static const TextStyle listHeader = AppTextStyle.listHeader;
  static const TextStyle rowTitle = AppTextStyle.rowTitle;
  static const TextStyle rowSubtitle = AppTextStyle.rowSubtitle;
  static const TextStyle chipLabel = AppTextStyle.chipLabel;
  static const TextStyle caption = AppTextStyle.caption;
  static const TextStyle micro = AppTextStyle.micro;
  static const TextStyle button = AppTextStyle.button;
  static const TextStyle buttonSmall = AppTextStyle.buttonSmall;
  static const TextStyle monospace = AppTextStyle.code;
  static const TextStyle monospaceSmall = AppTextStyle.codeSmall;

  static TextStyle withColor(Color color, [TextStyle? base]) =>
      AppTextStyle.withColor(color, base);
}

/// Flat compatibility alias over [AppTextStyle].
abstract final class NexaTypography {
  static const TextStyle display = AppTextStyle.display;
  static const TextStyle largeTitle = AppTextStyle.largeTitle;
  static const TextStyle title1 = AppTextStyle.title1;
  static const TextStyle title2 = AppTextStyle.title2;
  static const TextStyle title3 = AppTextStyle.title3;
  static const TextStyle headline = AppTextStyle.headline;
  static const TextStyle body = AppTextStyle.body;
  static const TextStyle callout = AppTextStyle.callout;
  static const TextStyle subheadline = AppTextStyle.subheadline;
  static const TextStyle footnote = AppTextStyle.footnote;
  static const TextStyle caption1 = AppTextStyle.caption1;
  static const TextStyle caption2 = AppTextStyle.caption2;
  static const TextStyle pageTitle = AppTextStyle.pageTitle;
  static const TextStyle sectionHeader = AppTextStyle.sectionHeader;
  static const TextStyle listHeader = AppTextStyle.listHeader;
  static const TextStyle rowTitle = AppTextStyle.rowTitle;
  static const TextStyle rowSubtitle = AppTextStyle.rowSubtitle;
  static const TextStyle chipLabel = AppTextStyle.chipLabel;
  static const TextStyle caption = AppTextStyle.caption;
  static const TextStyle micro = AppTextStyle.micro;
  static const TextStyle metricValue = AppTextStyle.metricValue;
  static const TextStyle statValue = AppTextStyle.statValue;
  static const TextStyle button = AppTextStyle.button;
  static const TextStyle buttonSmall = AppTextStyle.buttonSmall;
  static const TextStyle code = AppTextStyle.code;
}
