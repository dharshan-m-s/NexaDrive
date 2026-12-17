import 'app_shape.dart';

/// NexaDrive dimension tokens — Solar Grove Material 3 Expressive.
///
/// Layout uses a 4dp grid with an 8dp section rhythm. Shape is expressive but
/// purposeful and defined in one place: [AppShape]. The `radius*` constants
/// below are aliases over that scale, kept so existing widget code compiles
/// without maintaining a second radius vocabulary. Touch targets never fall
/// below 48dp.
abstract final class AppDimens {
  // -------------------------------------------------------------- spacing
  static const double space1 = 1;
  static const double space2 = 2;
  static const double space4 = 4;
  static const double space6 = 6;
  static const double space8 = 8;
  static const double space10 = 10;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space20 = 20;
  static const double space24 = 24;
  static const double space28 = 28;
  static const double space32 = 32;
  static const double space40 = 40;
  static const double space48 = 48;
  static const double space56 = 56;

  static const double space2xs = space4;
  static const double spaceXs = space8;
  static const double spaceSm = space12;
  static const double spaceMd = space16;
  static const double spaceLg = space20;
  static const double spaceXl = space24;
  static const double space2xl = space32;

  // ---------------------------------------------------------- page margins
  static const double pageMargin = 20;
  static const double pageMarginWide = 28;
  static const double contentMaxWidth = 1080;
  static const double rowInset = 20;

  // ------------------------------------------------------------- row sizes
  static const double listHeight = 68;
  static const double listHeightNarrow = 60;
  static const double listHeightLarge = 72;
  static const double listHeightHero = 76;
  static const double panelRadius = 20;

  // ------------------------------------------------------- shape aliases
  // Authoritative values live in [AppShape]. These aliases keep older call
  // sites compiling; new code should ask [AppShape] for a role directly.
  static const double radiusExtraSmall = AppShape.extraSmall;
  static const double radiusSmall = AppShape.small;
  static const double radiusStandard = AppShape.standard;
  static const double radiusInner = AppShape.control;
  static const double radiusMedium = AppShape.medium;
  static const double radiusLarge = AppShape.group;
  static const double radiusTile = AppShape.tile;
  static const double radiusCard = AppShape.group;
  static const double radiusHero = AppShape.card;
  static const double radiusPopup = AppShape.popup;
  static const double radiusSheet = AppShape.sheet;
  static const double radiusXLarge = AppShape.card;
  static const double radiusDialog = AppShape.dialog;
  static const double radiusPill = AppShape.pill;

  // ---------------------------------------------------------- breakpoints
  static const double breakpointCompactMax = 600;
  static const double breakpointMediumMax = 900;
  static const double breakpointExpandedMax = 1200;
  static const double breakpointLargeMin = 1200;

  // -------------------------------------------------------------- chrome
  static const double navRailWidth = 248;

  /// Full-width Material 3 navigation bar height on compact windows.
  static const double bottomNavHeight = 76;

  /// Compact transfer strip that floats immediately above the pill.
  static const double transferStripHeight = 56;
  static const double bottomNavMaxWidth = 560;
  static const double navBarHeight = 76;
  static const double navBarHeightLarge = 76;
  static const double toolbarHeight = 68;
  static const double toolbarHeightLarge = 96;
  static const double statusBarHeight = 24;
  static const double contextualBarHeight = 60;
  static const double segmentedHeight = 40;
  static const double componentHeight = 40;

  /// Dashboard gallery strip thumbnail.
  static const double photoStripTile = 104;

  // ---------------------------------------------------------- touch sizes
  static const double touchTarget = 48;
  static const double touchTargetLarge = 56;

  // ------------------------------------------------------------- icon sizes
  static const double iconSmall = 18;
  static const double iconSm = 18;
  static const double iconMedium = 24;
  static const double iconMd = 24;
  static const double iconLarge = 28;
  static const double iconLg = 28;
  static const double iconTile = 44;
  static const double iconTileLarge = 52;
  static const double iconHero = 64;

  // ------------------------------------------------------------ elevation
  /// Elevation is used only for floating controls and modals. Content is
  /// separated by tone and shape instead of shadows.
  static const double elevationNone = 0;
  static const double elevationSubtle = 1;
  static const double elevationLevel1 = 1;
  static const double elevationLevel2 = 2;
  static const double elevationLevel3 = 4;
  static const double elevationLevel4 = 6;
  static const double elevationSheet = 6;

  // ---------------------------------------------------------------- blur
  /// Compatibility-only. The default NexaDrive surface system is opaque;
  /// translucency is reserved for moments where it genuinely aids legibility.
  static const double blurLight = 8;
  static const double blurStandard = 16;
  static const double blurHeavy = 24;

  // ------------------------------------------------------------- density
  static double listHeightFor(AppDensity density) => switch (density) {
        AppDensity.comfortable => listHeight,
        AppDensity.compact => listHeightNarrow,
        AppDensity.immersive => listHeight,
      };
}

/// Three content densities (Comfortable / Compact / Immersive).
enum AppDensity { comfortable, compact, immersive }
