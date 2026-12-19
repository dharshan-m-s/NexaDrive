import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Loads real fonts into the test binding so screenshots render readable
/// type and icons instead of the block test font.
///
/// The app bundles Google Sans Flex under `assets/fonts/`. In the test binding
/// the default font draws every glyph as a filled block, which hides
/// typography and icon faults. This loads the bundled variable font and the
/// Flutter SDK's Material Icons when they exist on disk; returns `false` and
/// leaves the test font in place when they are not available (for example on a
/// minimal CI image).
Future<bool> loadRealTestFonts() async {
  final fontsDir = _materialFontsDir();
  if (fontsDir == null) return false;

  Future<void> loadFamily(String family, List<String> fileNames) async {
    final loader = FontLoader(family);
    var added = false;
    for (final name in fileNames) {
      final file = File('${fontsDir.path}/$name');
      if (!file.existsSync()) continue;
      final bytes = await file.readAsBytes();
      loader.addFont(
        Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
      );
      added = true;
    }
    if (added) await loader.load();
  }

  final bundled = File('assets/fonts/GoogleSansFlex-Variable.ttf');
  if (bundled.existsSync()) {
    final loader = FontLoader('GoogleSansFlex');
    final bytes = await bundled.readAsBytes();
    loader.addFont(
      Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
    await loader.load();
  }
  await loadFamily('MaterialIcons', const ['MaterialIcons-Regular.otf']);
  await loadSystemMonospace();
  return true;
}

/// Registers a real system monospace font under the app's `monospace` family
/// so code blocks, source files and inline code render as readable glyphs in
/// test captures instead of the Flutter block test font.
Future<void> loadSystemMonospace() async {
  const candidates = [
    '/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf',
    '/usr/share/fonts/liberation/LiberationMono-Regular.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf',
    '/usr/share/fonts/noto/NotoSansMono-Regular.ttf',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final loader = FontLoader('monospace');
    final bytes = await file.readAsBytes();
    loader.addFont(
      Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
    await loader.load();
    return;
  }
}

/// Gives every component style in [theme] the real test font family.
///
/// Component themes carry their own [TextStyle]s, so setting `fontFamily` on
/// the [TextTheme] alone leaves buttons, list tiles and dialogs on the block
/// test font. This copies each component style with [family] applied.
ThemeData withTestFontFamily(ThemeData theme,
    {String family = 'GoogleSansFlex'}) {
  TextStyle? styled(TextStyle? style) => style?.copyWith(fontFamily: family);

  WidgetStateProperty<TextStyle?>? states(
    WidgetStateProperty<TextStyle?>? property,
  ) {
    if (property == null) return null;
    return WidgetStateProperty.resolveWith(
      (widgetStates) => styled(property.resolve(widgetStates)),
    );
  }

  ButtonStyle? button(ButtonStyle? style) {
    if (style == null) return null;
    return style.copyWith(textStyle: states(style.textStyle));
  }

  final filled = theme.filledButtonTheme.style;
  final outlined = theme.outlinedButtonTheme.style;
  final text = theme.textButtonTheme.style;
  final segmented = theme.segmentedButtonTheme.style;
  final appBar = theme.appBarTheme;
  final listTile = theme.listTileTheme;
  final chip = theme.chipTheme;
  final searchBar = theme.searchBarTheme;
  final field = theme.inputDecorationTheme;
  final dialog = theme.dialogTheme;
  final snackBar = theme.snackBarTheme;
  final navBar = theme.navigationBarTheme;
  final popupMenu = theme.popupMenuTheme;
  final tooltip = theme.tooltipTheme;

  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: family),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: family),
    appBarTheme: appBar.copyWith(
      titleTextStyle: styled(appBar.titleTextStyle),
      toolbarTextStyle: styled(appBar.toolbarTextStyle),
    ),
    listTileTheme: listTile.copyWith(
      titleTextStyle: styled(listTile.titleTextStyle),
      subtitleTextStyle: styled(listTile.subtitleTextStyle),
      leadingAndTrailingTextStyle: styled(listTile.leadingAndTrailingTextStyle),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button(filled)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button(outlined)),
    textButtonTheme: TextButtonThemeData(style: button(text)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: button(segmented)),
    chipTheme: chip.copyWith(
      labelStyle: styled(chip.labelStyle),
      secondaryLabelStyle: styled(chip.secondaryLabelStyle),
    ),
    searchBarTheme: searchBar.copyWith(
      hintStyle: states(searchBar.hintStyle),
      textStyle: states(searchBar.textStyle),
    ),
    inputDecorationTheme: field.copyWith(
      hintStyle: styled(field.hintStyle),
      labelStyle: styled(field.labelStyle),
      floatingLabelStyle: styled(field.floatingLabelStyle),
      helperStyle: styled(field.helperStyle),
      errorStyle: styled(field.errorStyle),
    ),
    dialogTheme: dialog.copyWith(
      titleTextStyle: styled(dialog.titleTextStyle),
      contentTextStyle: styled(dialog.contentTextStyle),
    ),
    snackBarTheme: snackBar.copyWith(
      contentTextStyle: styled(snackBar.contentTextStyle),
    ),
    navigationBarTheme: navBar.copyWith(
      labelTextStyle: states(navBar.labelTextStyle),
    ),
    popupMenuTheme: popupMenu.copyWith(
      textStyle: styled(popupMenu.textStyle),
      labelTextStyle: states(popupMenu.labelTextStyle),
    ),
    tooltipTheme: tooltip.copyWith(textStyle: styled(tooltip.textStyle)),
  );
}

/// The Flutter SDK's material font directory, found from `FLUTTER_ROOT` or by
/// walking up from the test engine executable.
Directory? _materialFontsDir() {
  final candidates = <String>[];
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && root.isNotEmpty) {
    candidates.add('$root/bin/cache/artifacts/material_fonts');
  }
  var current = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    candidates.add('${current.path}/material_fonts');
    candidates.add('${current.path}/bin/cache/artifacts/material_fonts');
    if (current.parent.path == current.path) break;
    current = current.parent;
  }
  for (final path in candidates) {
    final dir = Directory(path);
    if (dir.existsSync() &&
        File('$path/Roboto-Regular.ttf').existsSync() &&
        File('$path/MaterialIcons-Regular.otf').existsSync()) {
      return dir;
    }
  }
  return null;
}
