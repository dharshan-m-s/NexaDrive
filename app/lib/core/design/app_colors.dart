import 'package:flutter/material.dart';

/// NexaDrive — Solar Grove colour system.
///
/// ## One authoritative source
///
/// [lightScheme] and [darkScheme] (and [highContrast]) are the single source of
/// truth. Every role helper below (`primaryFor`, `surfaceFor`, `warningFor`,
/// and so on) resolves through [scheme], so a component that asks for a
/// semantic role can never disagree with `Theme.of(context).colorScheme`.
///
/// The identity pairs sunlit chartreuse (growth, energy, the active signal)
/// with deep grove ink (calm, grounded, private storage), supported by iris
/// violet and warm apricot. Dark is the primary art-directed appearance: dark
/// forest-ink surfaces lifted by luminous chartreuse. Light is a separate
/// daylight composition of warm ivory-paper surfaces, deep moss primary and
/// soft lime containers. Success, warning and error hexes are defined once
/// and exposed through the status helpers.
abstract final class AppColors {
  /// The brand seed. Sunlit chartreuse.
  static const Color seed = Color(0xFFD7F36A);

  // ------------------------------------------------------------- grove dark
  static const Color canvasDark = Color(0xFF07100B);
  static const Color surfaceBaseDark = Color(0xFF0B1711);
  static const Color surfaceLowDark = Color(0xFF0F1E17);
  static const Color surfaceContainerDark = Color(0xFF14261D);
  static const Color surfaceHighDark = Color(0xFF1A3125);
  static const Color surfaceHighestDark = Color(0xFF223D2E);

  static const Color primaryDark = Color(0xFFD7F36A);
  static const Color onPrimaryDark = Color(0xFF1B2A00);
  static const Color primaryContainerDark = Color(0xFF3B5207);
  static const Color onPrimaryContainerDark = Color(0xFFEAFBC4);
  static const Color secondaryDark = Color(0xFFCABDFF);
  static const Color onSecondaryDark = Color(0xFF2A1A5E);
  static const Color secondaryContainerDark = Color(0xFF43327F);
  static const Color onSecondaryContainerDark = Color(0xFFE5DEFF);
  static const Color tertiaryDark = Color(0xFFFFB68F);
  static const Color onTertiaryDark = Color(0xFF4A1F06);
  static const Color tertiaryContainerDark = Color(0xFF6D3214);
  static const Color onTertiaryContainerDark = Color(0xFFFFDCC9);

  static const Color inkDark = Color(0xFFF4F8EE);
  static const Color inkMutedDark = Color(0xFFC4D1C2);
  static const Color mutedDark = Color(0xFF95A896);
  static const Color separatorDark = Color(0xFF254235);
  static const Color outlineDark = Color(0xFF809B87);
  static const Color selectionDark = primaryContainerDark;

  // ------------------------------------------------------------- ivory light
  static const Color canvasLight = Color(0xFFFAF8EE);
  static const Color surfaceBaseLight = Color(0xFFF2F1E2);
  static const Color surfaceLowLight = Color(0xFFEBECDB);
  static const Color surfaceContainerLight = Color(0xFFE3E6D3);
  static const Color surfaceHighLight = Color(0xFFD8DEC5);
  static const Color surfaceHighestLight = Color(0xFFCCD5B6);

  static const Color primaryLight = Color(0xFF46610A);
  static const Color onPrimaryLight = Color(0xFFFFFFFF);
  static const Color primaryContainerLight = Color(0xFFDFF4A6);
  static const Color onPrimaryContainerLight = Color(0xFF1B2A00);
  static const Color secondaryLight = Color(0xFF4F3DA6);
  static const Color onSecondaryLight = Color(0xFFFFFFFF);
  static const Color secondaryContainerLight = Color(0xFFE4DEFF);
  static const Color onSecondaryContainerLight = Color(0xFF24175F);
  static const Color tertiaryLight = Color(0xFF9A471B);
  static const Color onTertiaryLight = Color(0xFFFFFFFF);
  static const Color tertiaryContainerLight = Color(0xFFFFDCC9);
  static const Color onTertiaryContainerLight = Color(0xFF3A1605);

  static const Color inkLight = Color(0xFF111A0E);
  static const Color inkMutedLight = Color(0xFF3E4D39);
  static const Color mutedLight = Color(0xFF5B6B55);
  static const Color separatorLight = Color(0xFFC4D1B3);
  static const Color outlineLight = Color(0xFF5F7258);
  static const Color selectionLight = primaryContainerLight;

  // ---------------------------------------------------------- semantic status
  /// Semantic hexes for the Solar Grove direction. Light uses deeper
  /// equivalents where small text needs WCAG AA contrast on pale surfaces.
  static const Color semanticSuccess = Color(0xFF7BE8A6);
  static const Color semanticWarning = Color(0xFFF5CB6B);
  static const Color semanticError = Color(0xFFFF7B8A);

  static const Color successLight = Color(0xFF0B6B4F);
  static const Color successDark = semanticSuccess;
  static const Color warningLight = Color(0xFF7A5200);
  static const Color warningDark = semanticWarning;
  static const Color errorLight = Color(0xFFA82436);
  static const Color errorDark = semanticError;
  static const Color infoLight = secondaryLight;
  static const Color infoDark = secondaryDark;

  static const Color successContainerLight = Color(0xFFCDF0DC);
  static const Color onSuccessContainerLight = Color(0xFF063B2C);
  static const Color successContainerDark = Color(0xFF15483B);
  static const Color onSuccessContainerDark = Color(0xFFD4F7EC);

  static const Color warningContainerLight = Color(0xFFFFE9C2);
  static const Color onWarningContainerLight = Color(0xFF472A00);
  static const Color warningContainerDark = Color(0xFF573D00);
  static const Color onWarningContainerDark = Color(0xFFFFE9C2);

  static const Color errorContainerLight = Color(0xFFFFDADD);
  static const Color onErrorContainerLight = Color(0xFF410A14);
  static const Color errorContainerDark = Color(0xFF5C1F28);
  static const Color onErrorContainerDark = Color(0xFFFFDADD);

  static const Color infoContainerLight = secondaryContainerLight;
  static const Color onInfoContainerLight = onSecondaryContainerLight;
  static const Color infoContainerDark = secondaryContainerDark;
  static const Color onInfoContainerDark = onSecondaryContainerDark;

  // ---------------------------------------------------------- compatibility
  // Legacy names retained so existing widgets compile; all resolve to the
  // Solar Grove roles above.
  static const Color forestLight = primaryLight;
  static const Color forestDeepLight = onPrimaryContainerLight;
  static const Color forestSoftLight = primaryDark;
  static const Color forestDark = primaryDark;
  static const Color forestDeepDark = onPrimaryContainerDark;

  static const Color canvasSecondaryLight = surfaceBaseLight;
  static const Color canvasSecondaryDark = surfaceBaseDark;

  static const Color _primaryPressedLight = Color(0xFF344A06);
  static const Color _primaryPressedDark = Color(0xFFE6FF86);

  static final ColorScheme lightScheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.light,
  ).copyWith(
    primary: primaryLight,
    onPrimary: onPrimaryLight,
    primaryContainer: primaryContainerLight,
    onPrimaryContainer: onPrimaryContainerLight,
    secondary: secondaryLight,
    onSecondary: onSecondaryLight,
    secondaryContainer: secondaryContainerLight,
    onSecondaryContainer: onSecondaryContainerLight,
    tertiary: tertiaryLight,
    onTertiary: onTertiaryLight,
    tertiaryContainer: tertiaryContainerLight,
    onTertiaryContainer: onTertiaryContainerLight,
    surface: canvasLight,
    surfaceTint: Colors.transparent,
    onSurface: inkLight,
    onSurfaceVariant: inkMutedLight,
    surfaceContainerLowest: surfaceBaseLight,
    surfaceContainerLow: surfaceLowLight,
    surfaceContainer: surfaceContainerLight,
    surfaceContainerHigh: surfaceHighLight,
    surfaceContainerHighest: surfaceHighestLight,
    outline: outlineLight,
    outlineVariant: separatorLight,
    error: errorLight,
    onError: Colors.white,
    errorContainer: errorContainerLight,
    onErrorContainer: onErrorContainerLight,
    inverseSurface: surfaceContainerDark,
    onInverseSurface: inkDark,
    inversePrimary: primaryDark,
    shadow: const Color(0xFF0B1406),
    scrim: const Color(0xB30B1406),
  );

  static final ColorScheme darkScheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.dark,
  ).copyWith(
    primary: primaryDark,
    onPrimary: onPrimaryDark,
    primaryContainer: primaryContainerDark,
    onPrimaryContainer: onPrimaryContainerDark,
    secondary: secondaryDark,
    onSecondary: onSecondaryDark,
    secondaryContainer: secondaryContainerDark,
    onSecondaryContainer: onSecondaryContainerDark,
    tertiary: tertiaryDark,
    onTertiary: onTertiaryDark,
    tertiaryContainer: tertiaryContainerDark,
    onTertiaryContainer: onTertiaryContainerDark,
    surface: canvasDark,
    surfaceTint: Colors.transparent,
    onSurface: inkDark,
    onSurfaceVariant: inkMutedDark,
    surfaceContainerLowest: surfaceBaseDark,
    surfaceContainerLow: surfaceLowDark,
    surfaceContainer: surfaceContainerDark,
    surfaceContainerHigh: surfaceHighDark,
    surfaceContainerHighest: surfaceHighestDark,
    outline: outlineDark,
    outlineVariant: separatorDark,
    error: errorDark,
    onError: const Color(0xFF3B0710),
    errorContainer: errorContainerDark,
    onErrorContainer: onErrorContainerDark,
    inverseSurface: inkDark,
    onInverseSurface: canvasDark,
    inversePrimary: primaryLight,
    shadow: const Color(0xFF020805),
    scrim: const Color(0xCC020805),
  );

  static ColorScheme scheme(Brightness brightness) =>
      brightness == Brightness.dark ? darkScheme : lightScheme;

  /// A high-contrast interpretation of the same roles. Text, status and
  /// outline roles are strengthened without introducing a second palette.
  static ColorScheme highContrast(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return darkScheme.copyWith(
        surface: const Color(0xFF030805),
        surfaceContainerLowest: const Color(0xFF06100A),
        surfaceContainerLow: const Color(0xFF0B1B13),
        surfaceContainer: const Color(0xFF10251A),
        surfaceContainerHigh: const Color(0xFF173022),
        surfaceContainerHighest: const Color(0xFF1F3D2C),
        onSurface: Colors.white,
        onSurfaceVariant: const Color(0xFFD9E6D5),
        outline: const Color(0xFFB2CCB5),
        outlineVariant: const Color(0xFF6F8A75),
        primary: const Color(0xFFE2FF7A),
        onPrimary: const Color(0xFF172400),
        primaryContainer: const Color(0xFF4A640C),
        onPrimaryContainer: Colors.white,
        secondary: const Color(0xFFD9CEFF),
        secondaryContainer: const Color(0xFF4C3A8C),
        onSecondaryContainer: Colors.white,
        tertiary: const Color(0xFFFFC7A8),
        error: const Color(0xFFFF9CA6),
      );
    }
    return lightScheme.copyWith(
      surface: Colors.white,
      surfaceContainerLowest: const Color(0xFFFCFBF3),
      surfaceContainerLow: const Color(0xFFF0F2E2),
      surfaceContainer: const Color(0xFFE4E8D2),
      surfaceContainerHigh: const Color(0xFFD8DFC2),
      surfaceContainerHighest: const Color(0xFFCAD4B2),
      onSurface: const Color(0xFF081005),
      onSurfaceVariant: const Color(0xFF22331F),
      outline: const Color(0xFF3F5239),
      outlineVariant: const Color(0xFF7C8F75),
      primary: const Color(0xFF365000),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFC9E58F),
      onPrimaryContainer: const Color(0xFF111B00),
      secondary: const Color(0xFF3B2A87),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFC9BFFF),
      onSecondaryContainer: const Color(0xFF160A3D),
      tertiary: const Color(0xFF7E350E),
      error: const Color(0xFF8E1B2B),
    );
  }

  // --------------------------------------------------------------- primary
  static const Color accent = forestLight;
  static const Color accentDark = forestDark;
  static const Color primary = primaryLight;

  static const Color accentContainerLight = selectionLight;
  static const Color accentContainerDark = selectionDark;
  static const Color onAccentContainerLight = forestDeepLight;
  static const Color onAccentContainerDark = forestDeepDark;

  static const Color accentPressedLight = _primaryPressedLight;
  static const Color accentPressedDark = _primaryPressedDark;

  static const Color accentHighEmphasisLight = primaryLight;
  static const Color accentHighEmphasisDark = primaryDark;
  static const Color accentSubtleLight = selectionLight;
  static const Color accentSubtleDark = selectionDark;

  // ------------------------------------------------------------- secondary
  static const Color secondaryLightColor = secondaryLight;
  static const Color secondaryDarkColor = secondaryDark;
  static const Color secondaryContainerLightColor = secondaryContainerLight;
  static const Color secondaryContainerDarkColor = secondaryContainerDark;
  static const Color onSecondaryContainerLightColor =
      onSecondaryContainerLight;
  static const Color onSecondaryContainerDarkColor = onSecondaryContainerDark;

  // -------------------------------------------------------------- tertiary
  static const Color tertiaryLightColor = tertiaryLight;
  static const Color tertiaryDarkColor = tertiaryDark;
  static const Color tertiaryContainerLightColor = tertiaryContainerLight;
  static const Color tertiaryContainerDarkColor = tertiaryContainerDark;
  static const Color onTertiaryContainerLightColor =
      onTertiaryContainerLight;
  static const Color onTertiaryContainerDarkColor = onTertiaryContainerDark;

  // ------------------------------------------------------------ surfaces
  static const Color backgroundLight = canvasLight;
  static const Color backgroundDark = canvasDark;
  static const Color surfaceLight = canvasLight;
  static const Color surfaceDark = canvasDark;
  static const Color surfaceAltLight = surfaceBaseLight;
  static const Color surfaceAltDark = surfaceBaseDark;
  static const Color surfaceElevatedLight = surfaceBaseLight;
  static const Color surfaceElevatedDark = surfaceHighDark;
  static const Color surfacePressedLight = surfaceHighestLight;
  static const Color surfacePressedDark = surfaceHighestDark;

  static Color get surfaceGroupedLight => lightScheme.surfaceContainer;
  static Color get surfaceGroupedDark => darkScheme.surfaceContainer;
  static Color get surfaceGroupedAltLight => lightScheme.surfaceContainerHigh;
  static Color get surfaceGroupedAltDark => darkScheme.surfaceContainerHigh;

  // ----------------------------------------------------------------- ink
  static const Color textPrimaryLight = inkLight;
  static const Color textPrimaryDark = inkDark;
  static const Color textSecondaryLight = inkMutedLight;
  static const Color textSecondaryDark = inkMutedDark;
  static const Color textTertiaryLight = mutedLight;
  static const Color textTertiaryDark = mutedDark;
  static const Color textOnPrimaryLight = onPrimaryLight;
  static const Color textOnPrimaryDark = onPrimaryDark;
  static const Color textLink = primaryLight;
  static const Color textLinkDark = primaryDark;

  // ------------------------------------------------------------ dividers
  static const Color dividerLight = separatorLight;
  static const Color dividerDark = separatorDark;

  // ------------------------------------------------------------ status aliases
  static Color successFor(Brightness b) =>
      b == Brightness.dark ? successDark : successLight;
  static Color warningFor(Brightness b) =>
      b == Brightness.dark ? warningDark : warningLight;
  static Color errorFor(Brightness b) => scheme(b).error;
  static Color infoFor(Brightness b) => scheme(b).secondary;
  static Color successContainerFor(Brightness b) =>
      b == Brightness.dark ? successContainerDark : successContainerLight;
  static Color onSuccessContainerFor(Brightness b) => b == Brightness.dark
      ? onSuccessContainerDark
      : onSuccessContainerLight;
  static Color warningContainerFor(Brightness b) =>
      b == Brightness.dark ? warningContainerDark : warningContainerLight;
  static Color onWarningContainerFor(Brightness b) => b == Brightness.dark
      ? onWarningContainerDark
      : onWarningContainerLight;

  // ------------------------------------------- elevated chrome / selection
  static const Color glassSurfaceLight = surfaceBaseLight;
  static const Color glassSurfaceDark = surfaceHighDark;
  static const Color glassHighlightLight = Color(0x00000000);
  static const Color glassHighlightDark = Color(0x00000000);
  static const Color glassBorderLight = Color(0x40B5CEC6);
  static const Color glassBorderDark = Color(0x4021443D);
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
  static const List<Color> analyticsPaletteLight = [
    primaryLight,
    secondaryLight,
    Color(0xFF9A471B),
    Color(0xFF1F6E8C),
    Color(0xFF0B6B4F),
    Color(0xFF5B6B55),
  ];

  static const List<Color> analyticsPaletteDark = [
    primaryDark,
    secondaryDark,
    Color(0xFFFFB68F),
    Color(0xFF8FD8FF),
    Color(0xFF7ADFA8),
    Color(0xFFC4D1C2),
  ];

  static List<Color> analyticsPaletteFor(Brightness brightness) =>
      brightness == Brightness.dark
          ? analyticsPaletteDark
          : analyticsPaletteLight;

  // ------------------------------------------------------------ file icons
  static const Color filePdfLight = Color(0xFFB3263C);
  static const Color filePdfDark = Color(0xFFFF8A96);
  static const Color fileArchiveLight = Color(0xFF8A5A00);
  static const Color fileArchiveDark = Color(0xFFF5C66B);
  static const Color fileWordLight = Color(0xFF1F5D99);
  static const Color fileWordDark = Color(0xFF8EC5FF);
  static const Color fileSheetLight = Color(0xFF0E7B5F);
  static const Color fileSheetDark = Color(0xFF7ADFA8);
  static const Color fileSlidesLight = Color(0xFF9A4A2F);
  static const Color fileSlidesDark = Color(0xFFFFB59E);
  static const Color fileTextLight = Color(0xFF3F5A53);
  static const Color fileTextDark = Color(0xFFB2C9C2);
  static const Color fileCodeLight = Color(0xFF3E5876);
  static const Color fileCodeDark = Color(0xFF9FD0FF);
  static const Color fileAudioLight = Color(0xFF8A3B72);
  static const Color fileAudioDark = Color(0xFFF2A7D8);
  static const Color fileVideoLight = Color(0xFF4F3DA6);
  static const Color fileVideoDark = Color(0xFFC4B8FF);
  static const Color fileImageLight = Color(0xFF1F6E8C);
  static const Color fileImageDark = Color(0xFF8FD8FF);
  static const Color folderOchreLight = Color(0xFF8A6414);
  static const Color folderOchreDark = Color(0xFFF2D27A);
  static const Color folderSageLight = Color(0xFF4F6B12);
  static const Color folderSageDark = Color(0xFFD7F36A);

  // ------------------------------------------------------------ shadows
  static const Color shadowColorStrong = Color(0x66020805);
  static const Color shadowColorSoft = Color(0x240B1406);

  // ------------------------------------------------------------ scrims
  static const Color scrim = Color(0xB30B1406);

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

  /// Accessible muted metadata ink. On light the raw muted token is too quiet
  /// for small text on grouped surfaces; use secondary ink there and the exact
  /// muted token on the dark target.
  static Color textTertiaryFor(Brightness b) =>
      b == Brightness.dark ? mutedDark : inkMutedLight;

  /// The exact muted token for non-essential marks and decorative metadata.
  static Color mutedFor(Brightness b) =>
      b == Brightness.dark ? mutedDark : mutedLight;

  static Color dividerFor(Brightness b) => scheme(b).outlineVariant;

  static Color errorContainerFor(Brightness b) => scheme(b).errorContainer;
  static Color onErrorContainerFor(Brightness b) =>
      scheme(b).onErrorContainer;
  static Color infoContainerFor(Brightness b) => scheme(b).secondaryContainer;
  static Color onInfoContainerFor(Brightness b) =>
      scheme(b).onSecondaryContainer;
  static Color surfacePressedFor(Brightness b) =>
      scheme(b).surfaceContainerHighest;
  static Color surfaceElevatedFor(Brightness b) =>
      b == Brightness.dark ? surfaceElevatedDark : surfaceElevatedLight;

  // ------------------------------------------------------ surface aliases
  static Color systemBackgroundFor(Brightness b) => scheme(b).surface;
  static Color secondaryBackgroundFor(Brightness b) => surfaceAltFor(b);
  static Color surfaceGroupedFor(Brightness b) => scheme(b).surfaceContainer;
  static Color surfaceGroupedAltFor(Brightness b) =>
      scheme(b).surfaceContainerHigh;
  static Color surfaceAltFor(Brightness b) => scheme(b).surfaceContainerLowest;

  static Color labelPrimaryFor(Brightness b) => textPrimaryFor(b);
  static Color labelSecondaryFor(Brightness b) => textSecondaryFor(b);
  static Color labelTertiaryFor(Brightness b) => textTertiaryFor(b);
  static Color labelQuaternaryFor(Brightness b) => textTertiaryFor(b);
  static Color separatorFor(Brightness b) => dividerFor(b);
  static Color separatorOpaqueFor(Brightness b) => scheme(b).outlineVariant;
  static Color fillFor(Brightness b) => scheme(b).surfaceContainerHigh;
  static Color fillSecondaryFor(Brightness b) => scheme(b).surfaceContainer;
  static Color fillTertiaryFor(Brightness b) =>
      scheme(b).surfaceContainerHighest;
  static Color shadowColorFor(Brightness b) => scheme(b).shadow;
  static Color scrimFor(Brightness b) => scheme(b).scrim;

  // ------------------------------------------------------- hero text
  static const Color onGradientLight = onPrimaryLight;
  static const Color onGradientDark = onPrimaryContainerDark;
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
  static Color surfaceVariantFor(Brightness b) =>
      scheme(b).surfaceContainerHighest;
  static Color outlineFor(Brightness b) => scheme(b).outline;
  static Color inversePrimaryFor(Brightness b) => scheme(b).inversePrimary;
}
