import 'package:flutter/material.dart';

/// NexaDrive colour system — neutral expressive.
///
/// ## One authoritative source
///
/// [lightScheme] and [darkScheme] (and [highContrast]) are the single source of
/// truth. Every role helper below resolves through a semantic role so a
/// component can never disagree with `Theme.of(context).colorScheme`.
///
/// The base is a neutral tonal ladder: near-black charcoal canvas, medium
/// charcoal containers, lighter graphite raised surfaces and deep icon wells.
/// Colour carries meaning:
///
/// * lime — active state, storage progress, brand identity and success;
/// * blue — primary actions, upload and connection actions;
/// * lavender — secondary features, settings and supporting utilities;
/// * warm — attention and contextual features;
/// * red — destructive actions and errors.
///
/// Light mode is a separate warm-neutral composition, not an inversion of dark.
abstract final class AppColors {
  /// The brand seed. Sunlit lime.
  static const Color seed = Color(0xFFC9F26B);

  // ------------------------------------------------------- neutral charcoal
  static const Color canvasDark = Color(0xFF171719);
  static const Color surfaceBaseDark = Color(0xFF1E1E21);
  static const Color surfaceLowDark = Color(0xFF2E2E32);
  static const Color surfaceContainerDark = Color(0xFF37373A);
  static const Color surfaceHighDark = Color(0xFF414147);
  static const Color surfaceHighestDark = Color(0xFF4C4C54);

  /// Deep icon well behind expressive glyphs.
  static const Color wellDark = Color(0xFF20232E);

  // ------------------------------------------------------- expressive accents
  static const Color limeDark = Color(0xFFC9F26B);
  static const Color limeLight = Color(0xFF3F5A05);
  static const Color blueDark = Color(0xFF397CF5);
  static const Color blueLight = Color(0xFF1F5FD0);
  static const Color lavenderPanelDark = Color(0xFFDCC2F2);
  static const Color lavenderPanelLight = Color(0xFFEADCF7);
  static const Color warmDark = Color(0xFFF2B38A);
  static const Color warmLight = Color(0xFF9A471B);
  static const Color destructiveDark = Color(0xFFA51F1B);
  static const Color destructiveLight = Color(0xFFB3261E);

  static const Color primaryDark = limeDark;
  static const Color onPrimaryDark = Color(0xFF1A2600);
  static const Color primaryContainerDark = Color(0xFF3D520C);
  static const Color onPrimaryContainerDark = Color(0xFFE8FBC4);
  static const Color secondaryDark = Color(0xFFDCC2F2);
  static const Color onSecondaryDark = Color(0xFF35204A);
  static const Color secondaryContainerDark = Color(0xFF4A3560);
  static const Color onSecondaryContainerDark = Color(0xFFF1E3FF);
  static const Color tertiaryDark = Color(0xFFA8C7FF);
  static const Color onTertiaryDark = Color(0xFF0A2D5E);
  static const Color tertiaryContainerDark = Color(0xFF2C4F8A);
  static const Color onTertiaryContainerDark = Color(0xFFD9E7FF);

  static const Color inkDark = Color(0xFFF3F1EE);
  static const Color inkMutedDark = Color(0xFFC9C6D0);
  static const Color mutedDark = Color(0xFF9A97A4);
  static const Color separatorDark = Color(0xFF3D3D44);
  static const Color outlineDark = Color(0xFF8F8C99);
  static const Color selectionDark = primaryContainerDark;

  // ---------------------------------------------------- warm-neutral light
  static const Color canvasLight = Color(0xFFF8F5F0);
  static const Color surfaceBaseLight = Color(0xFFF2EEE8);
  static const Color surfaceLowLight = Color(0xFFEBE6DF);
  static const Color surfaceContainerLight = Color(0xFFE2DCD3);
  static const Color surfaceHighLight = Color(0xFFD9D2C8);
  static const Color surfaceHighestLight = Color(0xFFCFC7BC);
  static const Color wellLight = Color(0xFFE8E3DB);

  static const Color primaryLight = limeLight;
  static const Color onPrimaryLight = Color(0xFFFFFFFF);
  static const Color primaryContainerLight = Color(0xFFD9F2A6);
  static const Color onPrimaryContainerLight = Color(0xFF162400);
  static const Color secondaryLight = Color(0xFF6B4C93);
  static const Color onSecondaryLight = Color(0xFFFFFFFF);
  static const Color secondaryContainerLight = Color(0xFFEADCF7);
  static const Color onSecondaryContainerLight = Color(0xFF2B1A40);
  static const Color tertiaryLight = Color(0xFF1F5FD0);
  static const Color onTertiaryLight = Color(0xFFFFFFFF);
  static const Color tertiaryContainerLight = Color(0xFFD9E6FF);
  static const Color onTertiaryContainerLight = Color(0xFF001B45);

  static const Color inkLight = Color(0xFF1A191C);
  static const Color inkMutedLight = Color(0xFF48454E);
  static const Color mutedLight = Color(0xFF6C6873);
  static const Color separatorLight = Color(0xFFD3CDC4);
  static const Color outlineLight = Color(0xFF706C78);
  static const Color selectionLight = primaryContainerLight;

  // ---------------------------------------------------------- semantic status
  static const Color semanticSuccess = Color(0xFF8CE99A);
  static const Color semanticWarning = Color(0xFFF5CB6B);
  static const Color semanticError = Color(0xFFFFB4AB);

  static const Color successLight = Color(0xFF0B6B4F);
  static const Color successDark = semanticSuccess;
  static const Color warningLight = Color(0xFF7A5200);
  static const Color warningDark = semanticWarning;
  static const Color errorLight = Color(0xFFB3261E);
  static const Color errorDark = semanticError;
  static const Color infoLight = secondaryLight;
  static const Color infoDark = secondaryDark;

  static const Color successContainerLight = Color(0xFFD4F2DE);
  static const Color onSuccessContainerLight = Color(0xFF063B2C);
  static const Color successContainerDark = Color(0xFF1F4A3D);
  static const Color onSuccessContainerDark = Color(0xFFD4F7EC);

  static const Color warningContainerLight = Color(0xFFFFE9C2);
  static const Color onWarningContainerLight = Color(0xFF472A00);
  static const Color warningContainerDark = Color(0xFF5A3F12);
  static const Color onWarningContainerDark = Color(0xFFFFE9C2);

  static const Color errorContainerLight = Color(0xFFFFDAD6);
  static const Color onErrorContainerLight = Color(0xFF410002);
  static const Color errorContainerDark = Color(0xFFA51F1B);
  static const Color onErrorContainerDark = Color(0xFFFFE2DF);

  static const Color infoContainerLight = secondaryContainerLight;
  static const Color onInfoContainerLight = onSecondaryContainerLight;
  static const Color infoContainerDark = secondaryContainerDark;
  static const Color onInfoContainerDark = onSecondaryContainerDark;

  // ------------------------------------------- expressive feature panels
  static const Color heroLightSurface = Color(0xFF23232A);
  static const Color heroLightStart = Color(0xFF2B2B33);
  static const Color heroLightEnd = Color(0xFF1B1B20);
  static const Color heroOnLight = Color(0xFFF3F1EE);
  static const Color heroDarkAccent = Color(0xFFC9F26B);
  static const Color heroDarkMid = Color(0xFF3A3A40);
  static const Color heroDarkEnd = Color(0xFF2E2E33);

  // ---------------------------------------------------------- compatibility
  static const Color forestDark = primaryDark;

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
    shadow: const Color(0xFF14120F),
    scrim: const Color(0xB314120F),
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
    onError: const Color(0xFF690005),
    errorContainer: errorContainerDark,
    onErrorContainer: onErrorContainerDark,
    inverseSurface: inkDark,
    onInverseSurface: canvasDark,
    inversePrimary: primaryLight,
    shadow: const Color(0xFF000000),
    scrim: const Color(0xCC000000),
  );

  static ColorScheme scheme(Brightness brightness) =>
      brightness == Brightness.dark ? darkScheme : lightScheme;

  /// A high-contrast interpretation of the same roles. Text, status and
  /// outline roles are strengthened without introducing a second palette.
  static ColorScheme highContrast(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return darkScheme.copyWith(
        surface: const Color(0xFF050506),
        surfaceContainerLowest: const Color(0xFF101012),
        surfaceContainerLow: const Color(0xFF1C1C1F),
        surfaceContainer: const Color(0xFF28282C),
        surfaceContainerHigh: const Color(0xFF36363B),
        surfaceContainerHighest: const Color(0xFF46464D),
        onSurface: Colors.white,
        onSurfaceVariant: const Color(0xFFE7E4EC),
        outline: const Color(0xFFC9C6D2),
        outlineVariant: const Color(0xFF85828F),
        primary: const Color(0xFFDBFF80),
        onPrimary: const Color(0xFF111A00),
        primaryContainer: const Color(0xFF4C640C),
        onPrimaryContainer: Colors.white,
        secondary: const Color(0xFFEBD9FF),
        secondaryContainer: const Color(0xFF58407A),
        onSecondaryContainer: Colors.white,
        tertiary: const Color(0xFFBFD7FF),
        tertiaryContainer: const Color(0xFF31599C),
        onTertiaryContainer: Colors.white,
        error: const Color(0xFFFFC4BC),
        errorContainer: const Color(0xFFB3261E),
        onErrorContainer: Colors.white,
      );
    }
    return lightScheme.copyWith(
      surface: Colors.white,
      surfaceContainerLowest: const Color(0xFFF7F4EF),
      surfaceContainerLow: const Color(0xFFEDE8E1),
      surfaceContainer: const Color(0xFFE0D9D0),
      surfaceContainerHigh: const Color(0xFFD2CABF),
      surfaceContainerHighest: const Color(0xFFC5BCB0),
      onSurface: const Color(0xFF0A090B),
      onSurfaceVariant: const Color(0xFF242228),
      outline: const Color(0xFF48454E),
      outlineVariant: const Color(0xFF8C8792),
      primary: const Color(0xFF365000),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFC9E58F),
      onPrimaryContainer: const Color(0xFF111B00),
      secondary: const Color(0xFF573A7A),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFD6C2EC),
      onSecondaryContainer: const Color(0xFF1E1030),
      tertiary: const Color(0xFF104AA8),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFBCD3FF),
      onTertiaryContainer: const Color(0xFF00163A),
      error: const Color(0xFF8E1B16),
      errorContainer: const Color(0xFFF5C9C5),
      onErrorContainer: const Color(0xFF3A0000),
    );
  }

  // --------------------------------------------------------------- primary
  static const Color accent = primaryLight;
  static const Color accentDark = primaryDark;
  static const Color primary = primaryLight;

  // ------------------------------------------------------------ surfaces
  static const Color backgroundLight = canvasLight;
  static const Color backgroundDark = canvasDark;
  static const Color surfaceLight = canvasLight;
  static const Color surfaceDark = canvasDark;
  static const Color surfaceAltLight = surfaceBaseLight;
  static const Color surfaceAltDark = surfaceBaseDark;
  static const Color surfaceElevatedLight = surfaceContainerLight;
  static const Color surfaceElevatedDark = surfaceHighDark;
  static const Color surfacePressedLight = surfaceHighestLight;
  static const Color surfacePressedDark = surfaceHighestDark;

  // ----------------------------------------------------------------- ink
  static const Color textPrimaryLight = inkLight;
  static const Color textPrimaryDark = inkDark;
  static const Color textSecondaryLight = inkMutedLight;
  static const Color textSecondaryDark = inkMutedDark;
  static const Color textTertiaryLight = mutedLight;
  static const Color textTertiaryDark = mutedDark;
  static const Color textOnPrimaryLight = onPrimaryLight;
  static const Color textOnPrimaryDark = onPrimaryDark;
  static const Color textLink = tertiaryLight;
  static const Color textLinkDark = tertiaryDark;

  // ------------------------------------------------------------ dividers
  static const Color dividerLight = separatorLight;
  static const Color dividerDark = separatorDark;

  // ------------------------------------------------------- expressive roles
  /// Primary action fill (blue): upload, connection and confirm actions.
  static Color blueFor(Brightness b) =>
      b == Brightness.dark ? blueDark : blueLight;
  static const Color onBlue = Color(0xFFFFFFFF);

  /// Lavender feature panel fill and its ink.
  static Color lavenderPanelFor(Brightness b) =>
      b == Brightness.dark ? lavenderPanelDark : lavenderPanelLight;
  static Color onLavenderPanelFor(Brightness b) =>
      b == Brightness.dark ? const Color(0xFF2B1A3D) : const Color(0xFF2B1A40);

  /// Lime identity panel fill and its ink (storage, active, brand moments).
  static Color limePanelFor(Brightness b) =>
      b == Brightness.dark ? limeDark : primaryContainerLight;
  static Color onLimePanelFor(Brightness b) =>
      b == Brightness.dark ? const Color(0xFF1A2600) : onPrimaryContainerLight;

  /// Warm contextual panel fill and its ink.
  static Color warmPanelFor(Brightness b) =>
      b == Brightness.dark ? const Color(0xFF5A3318) : const Color(0xFFFFDCC9);
  static Color onWarmPanelFor(Brightness b) =>
      b == Brightness.dark ? const Color(0xFFFFDCC9) : const Color(0xFF3A1605);

  /// Strong destructive action fill and its ink.
  static Color destructiveFor(Brightness b) =>
      b == Brightness.dark ? destructiveDark : destructiveLight;
  static const Color onDestructive = Color(0xFFFFFFFF);

  /// Deep icon well behind expressive glyphs.
  static Color wellFor(Brightness b) =>
      b == Brightness.dark ? wellDark : wellLight;

  // ------------------------------------------------------------ status aliases
  static Color successFor(Brightness b) =>
      b == Brightness.dark ? successDark : successLight;
  static Color warningFor(Brightness b) =>
      b == Brightness.dark ? warningDark : warningLight;
  static Color errorFor(Brightness b) => scheme(b).error;
  static Color infoFor(Brightness b) => scheme(b).secondary;
  static Color successContainerFor(Brightness b) =>
      b == Brightness.dark ? successContainerDark : successContainerLight;
  static Color onSuccessContainerFor(Brightness b) =>
      b == Brightness.dark ? onSuccessContainerDark : onSuccessContainerLight;
  static Color warningContainerFor(Brightness b) =>
      b == Brightness.dark ? warningContainerDark : warningContainerLight;
  static Color onWarningContainerFor(Brightness b) =>
      b == Brightness.dark ? onWarningContainerDark : onWarningContainerLight;

  // ---------------------------------------------------------- analytics
  static const List<Color> analyticsPaletteLight = [
    blueLight,
    secondaryLight,
    Color(0xFF9A471B),
    Color(0xFF1F6E8C),
    Color(0xFF4A6708),
    Color(0xFF6C6873),
  ];

  static const List<Color> analyticsPaletteDark = [
    blueDark,
    lavenderPanelDark,
    Color(0xFFF2B38A),
    Color(0xFF8FD8FF),
    Color(0xFF8CE99A),
    Color(0xFFC9C6D0),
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
  static const Color fileTextLight = Color(0xFF4A4A52);
  static const Color fileTextDark = Color(0xFFC2C0CA);
  static const Color fileCodeLight = Color(0xFF3E5876);
  static const Color fileCodeDark = Color(0xFF9FD0FF);
  static const Color fileAudioLight = Color(0xFF8A3B72);
  static const Color fileAudioDark = Color(0xFFF2A7D8);
  static const Color fileVideoLight = Color(0xFF5B3DB8);
  static const Color fileVideoDark = Color(0xFFC4B8FF);
  static const Color fileImageLight = Color(0xFF1F6E8C);
  static const Color fileImageDark = Color(0xFF8FD8FF);
  static const Color folderOchreLight = Color(0xFF8A6414);
  static const Color folderOchreDark = Color(0xFFF2D27A);
  static const Color folderSageLight = Color(0xFF4F6B12);
  static const Color folderSageDark = Color(0xFFC9F26B);

  // ------------------------------------------------------------ shadows
  static const Color shadowColorStrong = Color(0x66000000);
  static const Color shadowColorSoft = Color(0x24000000);

  // ------------------------------------------------------------ scrims
  static const Color scrim = Color(0xB3000000);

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

  /// Accessible muted metadata ink.
  static Color textTertiaryFor(Brightness b) =>
      b == Brightness.dark ? mutedDark : inkMutedLight;

  /// The exact muted token for non-essential marks and decorative metadata.
  static Color mutedFor(Brightness b) =>
      b == Brightness.dark ? mutedDark : mutedLight;

  static Color dividerFor(Brightness b) => scheme(b).outlineVariant;

  static Color errorContainerFor(Brightness b) => scheme(b).errorContainer;
  static Color onErrorContainerFor(Brightness b) => scheme(b).onErrorContainer;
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
