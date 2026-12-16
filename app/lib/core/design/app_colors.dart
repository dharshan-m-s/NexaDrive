import 'package:flutter/material.dart';

/// NexaDrive colour system — warm paper and deep cobalt Material 3.
///
/// ## One authoritative source
///
/// [lightScheme] and [darkScheme] (and [highContrast]) are the single source of
/// truth. Every role helper below (`primaryFor`, `surfaceFor`, `warningFor`,
/// and so on) resolves through [scheme], so a component that asks for a
/// semantic role can never disagree with `Theme.of(context).colorScheme`.
///
/// The named constants are the palette values that the schemes are built from.
/// They stay public because screens and tests use them for static decoration,
/// but if a value changes, it must change in the scheme first.
///
/// The palette is a warm sand/ivory neutral ladder with one deep cobalt accent:
/// primary actions, navigation selection, the storage hero and meaningful
/// states. Amber is the tertiary attention tone and is also the `warning` role.
/// Success green and error brick stay reserved for status meaning.
abstract final class AppColors {
  /// The brand seed. Deep cobalt, used for state and identity.
  static const Color seed = Color(0xFF2546B8);

  // ------------------------------------------------------ neutral foundation
  // Each step is clearly separable, so the hierarchy reads without a border.
  static const Color canvasLight = Color(0xFFFAF7F2);
  static const Color canvasSecondaryLight = Color(0xFFF0ECE3);
  static const Color inkLight = Color(0xFF1A1917);
  static const Color inkMutedLight = Color(0xFF5F5A52);
  static const Color separatorLight = Color(0xFFD9D2C5);
  static const Color selectionLight = Color(0xFFDDE4FF);

  /// Compatibility names kept for source compatibility. They are the cobalt
  /// primary, not a green brand colour. [scheme] is authoritative at runtime.
  static const Color forestLight = Color(0xFF2546B8);
  static const Color forestDeepLight = Color(0xFF0B1C55);
  static const Color forestSoftLight = Color(0xFF8FA8FF);

  /// Dark uses a graphite-indigo ladder, not an inverted ivory one.
  static const Color canvasDark = Color(0xFF111318);
  static const Color canvasSecondaryDark = Color(0xFF1B1E26);
  static const Color inkDark = Color(0xFFECE9E3);
  static const Color inkMutedDark = Color(0xFFAEB3BF);
  static const Color separatorDark = Color(0xFF3A4152);
  static const Color selectionDark = Color(0xFF27408F);
  static const Color forestDark = Color(0xFFB4C8FF);
  static const Color forestDeepDark = Color(0xFFDDE4FF);

  // Dark primary pressed derivative — retained as a compatibility token.
  static const Color _primaryPressedLight = Color(0xFF1A3395);
  static const Color _primaryPressedDark = Color(0xFF9DB9FF);

  static final ColorScheme lightScheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.light,
  ).copyWith(
    primary: forestLight,
    onPrimary: Colors.white,
    primaryContainer: selectionLight,
    onPrimaryContainer: forestDeepLight,
    secondary: const Color(0xFF5A5C6B),
    onSecondary: Colors.white,
    secondaryContainer: const Color(0xFFE7E4EF),
    onSecondaryContainer: const Color(0xFF1D1C24),
    tertiary: const Color(0xFF8A5A00),
    onTertiary: Colors.white,
    tertiaryContainer: const Color(0xFFFFE0B0),
    onTertiaryContainer: const Color(0xFF3F2600),
    surface: canvasLight,
    surfaceTint: Colors.transparent,
    onSurface: inkLight,
    onSurfaceVariant: inkMutedLight,
    surfaceContainerLowest: const Color(0xFFFFFFFF),
    surfaceContainerLow: const Color(0xFFF3EFE7),
    surfaceContainer: const Color(0xFFECE7DD),
    surfaceContainerHigh: const Color(0xFFE4DED2),
    surfaceContainerHighest: const Color(0xFFDBD4C6),
    outline: const Color(0xFF7A7568),
    outlineVariant: separatorLight,
    error: const Color(0xFFB3261E),
    onError: Colors.white,
    errorContainer: const Color(0xFFF9DEDC),
    onErrorContainer: const Color(0xFF410E0B),
    inverseSurface: const Color(0xFF262A33),
    onInverseSurface: const Color(0xFFF3EFE7),
    inversePrimary: forestSoftLight,
    shadow: const Color(0x241A1917),
    scrim: const Color(0x66000000),
  );

  static final ColorScheme darkScheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.dark,
  ).copyWith(
    primary: forestDark,
    onPrimary: forestDeepLight,
    primaryContainer: selectionDark,
    onPrimaryContainer: forestDeepDark,
    secondary: const Color(0xFFC3C5D0),
    onSecondary: const Color(0xFF2B2D38),
    secondaryContainer: const Color(0xFF343641),
    onSecondaryContainer: const Color(0xFFE3E1EC),
    tertiary: const Color(0xFFE8C17A),
    onTertiary: const Color(0xFF3F2600),
    tertiaryContainer: const Color(0xFF5A3D00),
    onTertiaryContainer: const Color(0xFFFFE0B0),
    surface: canvasDark,
    surfaceTint: Colors.transparent,
    onSurface: inkDark,
    onSurfaceVariant: inkMutedDark,
    surfaceContainerLowest: const Color(0xFF0B0D12),
    surfaceContainerLow: const Color(0xFF171A21),
    surfaceContainer: const Color(0xFF1D212A),
    surfaceContainerHigh: const Color(0xFF252A35),
    surfaceContainerHighest: const Color(0xFF303748),
    outline: const Color(0xFF8F96A8),
    outlineVariant: separatorDark,
    error: const Color(0xFFFFB4AB),
    onError: const Color(0xFF690005),
    errorContainer: const Color(0xFF93000A),
    onErrorContainer: const Color(0xFFFFDAD6),
    inverseSurface: const Color(0xFFECE9E3),
    onInverseSurface: canvasDark,
    inversePrimary: forestLight,
    shadow: const Color(0x66000000),
    scrim: const Color(0x66000000),
  );

  static ColorScheme scheme(Brightness brightness) =>
      brightness == Brightness.dark ? darkScheme : lightScheme;

  /// A high-contrast interpretation of the same roles. It raises text and
  /// outline roles without introducing a second colour language.
  static ColorScheme highContrast(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return darkScheme.copyWith(
        surface: const Color(0xFF07080B),
        surfaceContainerLowest: const Color(0xFF050608),
        surfaceContainerLow: const Color(0xFF14171E),
        surfaceContainer: const Color(0xFF1A1F29),
        surfaceContainerHigh: const Color(0xFF222834),
        surfaceContainerHighest: const Color(0xFF2D3444),
        onSurface: Colors.white,
        onSurfaceVariant: const Color(0xFFE6E6E0),
        outline: const Color(0xFFE6E6E0),
        outlineVariant: const Color(0xFFA0A6B5),
        primary: forestDeepDark,
        onPrimary: const Color(0xFF050A1A),
        primaryContainer: selectionDark,
        onPrimaryContainer: Colors.white,
        error: const Color(0xFFFFB4AB),
      );
    }
    return lightScheme.copyWith(
      surface: const Color(0xFFFFFFFF),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: canvasSecondaryLight,
      surfaceContainer: const Color(0xFFE6DFD2),
      surfaceContainerHigh: canvasSecondaryLight,
      surfaceContainerHighest: const Color(0xFFDBD4C6),
      onSurface: const Color(0xFF0E0E0D),
      onSurfaceVariant: const Color(0xFF33322E),
      outline: const Color(0xFF3A4152),
      outlineVariant: const Color(0xFF7A7568),
      primary: forestDeepLight,
      onPrimary: Colors.white,
      primaryContainer: selectionLight,
      onPrimaryContainer: forestDeepLight,
      error: const Color(0xFF8C1D18),
    );
  }

  // --------------------------------------------------------------- primary
  /// Compatibility alias names. The values mirror the scheme roles exactly.
  static const Color accent = forestLight;
  static const Color accentDark = forestDark;
  static const Color primary = forestLight;
  static const Color primaryDark = forestDark;

  static const Color accentContainerLight = selectionLight;
  static const Color accentContainerDark = selectionDark;
  static const Color onAccentContainerLight = forestDeepLight;
  static const Color onAccentContainerDark = forestDeepDark;

  static const Color accentPressedLight = _primaryPressedLight;
  static const Color accentPressedDark = _primaryPressedDark;

  /// Contrast-safe accent for text and icons on plain surfaces.
  static const Color accentHighEmphasisLight = forestLight;
  static const Color accentHighEmphasisDark = forestDark;

  static const Color accentSubtleLight = selectionLight;
  static const Color accentSubtleDark = selectionDark;

  // ------------------------------------------------------------- secondary
  static const Color secondaryLight = Color(0xFF5A5C6B);
  static const Color secondaryDark = Color(0xFFC3C5D0);
  static const Color secondaryContainerLight = Color(0xFFE7E4EF);
  static const Color secondaryContainerDark = Color(0xFF343641);
  static const Color onSecondaryContainerLight = Color(0xFF1D1C24);
  static const Color onSecondaryContainerDark = Color(0xFFE3E1EC);

  // -------------------------------------------------------------- tertiary
  /// A restrained amber used only for warm semantic emphasis and warnings.
  static const Color tertiaryLight = Color(0xFF8A5A00);
  static const Color tertiaryDark = Color(0xFFE8C17A);
  static const Color tertiaryContainerLight = Color(0xFFFFE0B0);
  static const Color tertiaryContainerDark = Color(0xFF5A3D00);
  static const Color onTertiaryContainerLight = Color(0xFF3F2600);
  static const Color onTertiaryContainerDark = Color(0xFFFFE0B0);

  // ------------------------------------------------------------ surfaces
  static const Color backgroundLight = canvasLight;
  static const Color backgroundDark = canvasDark;

  static const Color surfaceLight = canvasLight;
  static const Color surfaceDark = canvasDark;

  static const Color surfaceAltLight = canvasSecondaryLight;
  static const Color surfaceAltDark = canvasSecondaryDark;

  static const Color surfaceElevatedLight = Color(0xFFFFFFFF);
  static const Color surfaceElevatedDark = Color(0xFF252A35);

  /// Pressed/selected neutral surface — matches `surfaceContainerHighest`.
  static const Color surfacePressedLight = Color(0xFFDBD4C6);
  static const Color surfacePressedDark = Color(0xFF303748);

  /// Grouped content uses the neutral secondary canvas.
  static Color get surfaceGroupedLight => lightScheme.surfaceContainerLow;
  static Color get surfaceGroupedDark => darkScheme.surfaceContainerLow;
  static Color get surfaceGroupedAltLight => lightScheme.surfaceContainer;
  static Color get surfaceGroupedAltDark => darkScheme.surfaceContainer;

  // ----------------------------------------------------------------- ink
  static const Color textPrimaryLight = inkLight;
  static const Color textPrimaryDark = inkDark;

  static const Color textSecondaryLight = inkMutedLight;
  static const Color textSecondaryDark = inkMutedDark;

  /// Third ink level for tertiary metadata. Slightly quieter than
  /// [inkMutedLight]/[inkMutedDark] but still above 4.5:1 on content surfaces.
  static const Color textTertiaryLight = Color(0xFF6A655B);
  static const Color textTertiaryDark = Color(0xFF979DAA);

  static const Color textOnPrimaryLight = Colors.white;
  static const Color textOnPrimaryDark = forestDeepLight;

  static const Color textLink = forestLight;
  static const Color textLinkDark = forestDark;

  // ------------------------------------------------------------ dividers
  static const Color dividerLight = separatorLight;
  static const Color dividerDark = separatorDark;

  // ------------------------------------------------------------ status
  /// Status colours stay restrained and meaningful. Warning shares the amber
  /// tertiary role; error shares the Material error role; success keeps its
  /// own green and info shares the brand cobalt.
  static const Color successLight = Color(0xFF176B4D);
  static const Color successDark = Color(0xFF8FD6B8);
  static const Color warningLight = tertiaryLight;
  static const Color warningDark = tertiaryDark;
  static const Color errorLight = Color(0xFFB3261E);
  static const Color errorDark = Color(0xFFFFB4AB);
  static const Color infoLight = forestLight;
  static const Color infoDark = forestDark;

  static const Color successContainerLight = Color(0xFFD7ECE2);
  static const Color onSuccessContainerLight = Color(0xFF0C3B2A);
  static const Color successContainerDark = Color(0xFF1F4A3A);
  static const Color onSuccessContainerDark = Color(0xFFD7ECE2);

  static const Color warningContainerLight = tertiaryContainerLight;
  static const Color onWarningContainerLight = onTertiaryContainerLight;
  static const Color warningContainerDark = tertiaryContainerDark;
  static const Color onWarningContainerDark = onTertiaryContainerDark;

  static const Color errorContainerLight = Color(0xFFF9DEDC);
  static const Color onErrorContainerLight = Color(0xFF410E0B);
  static const Color errorContainerDark = Color(0xFF93000A);
  static const Color onErrorContainerDark = Color(0xFFFFDAD6);

  static const Color infoContainerLight = selectionLight;
  static const Color onInfoContainerLight = forestDeepLight;
  static const Color infoContainerDark = selectionDark;
  static const Color onInfoContainerDark = forestDeepDark;

  // ------------------------------------------- elevated chrome / selection
  /// Compatibility surface wrapper paints a solid neutral surface. No optical
  /// glass material is used by the NexaDrive design system.
  static const Color glassSurfaceLight = Color(0xFFFFFFFF);
  static const Color glassSurfaceDark = Color(0xFF252A35);
  static const Color glassHighlightLight = Color(0x00000000);
  static const Color glassHighlightDark = Color(0x00000000);
  static const Color glassBorderLight = Color(0x40E4DED2);
  static const Color glassBorderDark = Color(0x403A4152);
  static const Color glassSelectionLight = selectionLight;
  static const Color glassSelectionDark = selectionDark;

  static Color glassSurfaceFor(Brightness b) =>
      b == Brightness.dark ? glassSurfaceDark : glassSurfaceLight;
  static Color glassHighlightFor(Brightness b) =>
      b == Brightness.dark ? glassHighlightDark : glassHighlightLight;
  static Color glassBorderFor(Brightness b) =>
      b == Brightness.dark ? glassBorderDark : glassBorderLight;
  static Color glassSelectionFor(Brightness b) =>
      b == Brightness.dark ? glassSelectionDark : glassSelectionLight;

  // ---------------------------------------------------------- analytics
  /// Muted qualitative hues. Brand cobalt leads, then amber, brick, teal,
  /// slate and mauve.
  static const List<Color> analyticsPaletteLight = [
    Color(0xFF2546B8),
    Color(0xFF8A5A00),
    Color(0xFFB3261E),
    Color(0xFF2F7A78),
    Color(0xFF5E6B8A),
    Color(0xFF8A6078),
  ];

  static const List<Color> analyticsPaletteDark = [
    Color(0xFFB4C8FF),
    Color(0xFFE8C17A),
    Color(0xFFFFB4AB),
    Color(0xFF97CFCD),
    Color(0xFFB3C0DC),
    Color(0xFFD7B0C8),
  ];

  static List<Color> analyticsPaletteFor(Brightness brightness) =>
      brightness == Brightness.dark
          ? analyticsPaletteDark
          : analyticsPaletteLight;

  // ------------------------------------------------------------ file icons
  /// Restrained format identities shared by list, grid, search, shared and
  /// dashboard presentation. Each family is a different hue so a file type is
  /// readable at a glance, but every hue stays muted.
  static const Color filePdfLight = Color(0xFFB3261E);
  static const Color filePdfDark = Color(0xFFFFB4AB);
  static const Color fileArchiveLight = Color(0xFF8A6A24);
  static const Color fileArchiveDark = Color(0xFFE8C17A);
  static const Color fileWordLight = Color(0xFF2F5D8A);
  static const Color fileWordDark = Color(0xFFA4C4E4);
  static const Color fileSheetLight = Color(0xFF176B4D);
  static const Color fileSheetDark = Color(0xFF8FD6B8);
  static const Color fileSlidesLight = Color(0xFF9A5526);
  static const Color fileSlidesDark = Color(0xFFE7B892);
  static const Color fileTextLight = Color(0xFF5F5A52);
  static const Color fileTextDark = Color(0xFFAEB3BF);
  static const Color fileCodeLight = Color(0xFF4A5568);
  static const Color fileCodeDark = Color(0xFFB4C2D6);
  static const Color fileAudioLight = Color(0xFF8A5478);
  static const Color fileAudioDark = Color(0xFFD7AFCC);
  static const Color fileVideoLight = Color(0xFF6B5B8E);
  static const Color fileVideoDark = Color(0xFFC3B4E6);
  static const Color fileImageLight = Color(0xFF4F6A78);
  static const Color fileImageDark = Color(0xFFA9C3CF);
  static const Color folderOchreLight = Color(0xFFA47D4D);
  static const Color folderOchreDark = Color(0xFFD8B88C);
  static const Color folderSageLight = Color(0xFF6F8A86);
  static const Color folderSageDark = Color(0xFFA9C6C2);

  // ------------------------------------------------------------ shadows
  static const Color shadowColorStrong = Color(0x66000000);
  static const Color shadowColorSoft = Color(0x241A1917);

  // ------------------------------------------------------------ scrims
  /// Neutral modal scrim. The scheme owns the role; this alias is the base.
  static const Color scrim = Color(0x66000000);

  // ----------------------------------------------------------------- api
  static Color accentFor(Brightness b) => scheme(b).primary;

  static Color accentTextFor(Brightness b) => scheme(b).primary;

  static Color accentSubtleFor(Brightness b) => scheme(b).primaryContainer;

  static Color backgroundFor(Brightness b) => scheme(b).surface;

  static Color onAccentFor(Brightness b) => scheme(b).onPrimary;

  static Color accentContainerFor(Brightness b) => scheme(b).primaryContainer;

  static Color onAccentContainerFor(Brightness b) =>
      scheme(b).onPrimaryContainer;

  static Color textPrimaryFor(Brightness b) => scheme(b).onSurface;

  static Color surfaceFor(Brightness b) => scheme(b).surface;

  static Color textSecondaryFor(Brightness b) => scheme(b).onSurfaceVariant;

  static Color textTertiaryFor(Brightness b) =>
      b == Brightness.dark ? textTertiaryDark : textTertiaryLight;

  static Color dividerFor(Brightness b) => scheme(b).outlineVariant;

  static Color successFor(Brightness b) =>
      b == Brightness.dark ? successDark : successLight;

  static Color warningFor(Brightness b) => scheme(b).tertiary;

  static Color errorFor(Brightness b) => scheme(b).error;

  static Color infoFor(Brightness b) => scheme(b).primary;

  static Color successContainerFor(Brightness b) =>
      b == Brightness.dark ? successContainerDark : successContainerLight;

  static Color onSuccessContainerFor(Brightness b) =>
      b == Brightness.dark ? onSuccessContainerDark : onSuccessContainerLight;

  static Color warningContainerFor(Brightness b) => scheme(b).tertiaryContainer;

  static Color onWarningContainerFor(Brightness b) =>
      scheme(b).onTertiaryContainer;

  static Color errorContainerFor(Brightness b) => scheme(b).errorContainer;

  static Color onErrorContainerFor(Brightness b) => scheme(b).onErrorContainer;

  static Color infoContainerFor(Brightness b) => scheme(b).primaryContainer;

  static Color onInfoContainerFor(Brightness b) => scheme(b).onPrimaryContainer;

  static Color surfacePressedFor(Brightness b) =>
      scheme(b).surfaceContainerHighest;

  static Color surfaceElevatedFor(Brightness b) =>
      b == Brightness.dark ? surfaceElevatedDark : surfaceElevatedLight;

  // ------------------------------------------------------ surface aliases
  static Color systemBackgroundFor(Brightness b) => scheme(b).surface;
  static Color secondaryBackgroundFor(Brightness b) => surfaceAltFor(b);
  static Color surfaceGroupedFor(Brightness b) => scheme(b).surfaceContainerLow;
  static Color surfaceGroupedAltFor(Brightness b) => scheme(b).surfaceContainer;
  static Color surfaceAltFor(Brightness b) =>
      b == Brightness.dark ? surfaceAltDark : surfaceAltLight;

  static Color labelPrimaryFor(Brightness b) => textPrimaryFor(b);
  static Color labelSecondaryFor(Brightness b) => textSecondaryFor(b);
  static Color labelTertiaryFor(Brightness b) => textTertiaryFor(b);
  static Color labelQuaternaryFor(Brightness b) => textTertiaryFor(b);

  static Color separatorFor(Brightness b) => dividerFor(b);
  static Color separatorOpaqueFor(Brightness b) => scheme(b).outlineVariant;

  static Color fillFor(Brightness b) => surfaceAltFor(b);
  static Color fillSecondaryFor(Brightness b) => surfaceAltFor(b);
  static Color fillTertiaryFor(Brightness b) => surfacePressedFor(b);

  static Color shadowColorFor(Brightness b) => scheme(b).shadow;
  static Color scrimFor(Brightness b) => scheme(b).scrim;

  // ------------------------------------------------------- flat hero text
  /// Kept for compatibility with legacy hero code. Storage uses a flat
  /// editorial summary, so these resolve to ordinary ink rather than gradient
  /// contrast.
  static const Color onGradientLight = inkLight;
  static const Color onGradientDark = inkDark;

  static Color heroTextOnGradient(Brightness b) =>
      b == Brightness.dark ? onGradientDark : onGradientLight;

  // ------------------------------------------------------ M3 role helpers
  static Color primaryFor(Brightness b) => scheme(b).primary;
  static Color onPrimaryFor(Brightness b) => scheme(b).onPrimary;
  static Color primaryContainerFor(Brightness b) => scheme(b).primaryContainer;
  static Color onPrimaryContainerFor(Brightness b) =>
      scheme(b).onPrimaryContainer;
  static Color secondaryFor(Brightness b) => scheme(b).secondary;
  static Color secondaryContainerFor(Brightness b) =>
      scheme(b).secondaryContainer;
  static Color onSecondaryContainerFor(Brightness b) =>
      scheme(b).onSecondaryContainer;
  static Color tertiaryFor(Brightness b) => scheme(b).tertiary;
  static Color tertiaryContainerFor(Brightness b) =>
      scheme(b).tertiaryContainer;
  static Color onTertiaryContainerFor(Brightness b) =>
      scheme(b).onTertiaryContainer;

  /// Deprecated Material 2 name; resolves to `surfaceContainerHighest`, the
  /// closest Material 3 equivalent.
  static Color surfaceVariantFor(Brightness b) =>
      scheme(b).surfaceContainerHighest;
  static Color outlineFor(Brightness b) => scheme(b).outline;
  static Color inversePrimaryFor(Brightness b) => scheme(b).inversePrimary;
}
