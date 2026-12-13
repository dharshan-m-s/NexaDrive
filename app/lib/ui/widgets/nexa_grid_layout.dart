/// Shared grid-density vocabulary for galleries and file browsers.
///
/// Column count is a user preference, not a screen-specific styling choice:
/// Files and Photos use the same range, labels and persistence semantics.
///
/// Density is changed by pinching the grid; there is no manual picker.
abstract final class NexaGridLayout {
  static const int minColumns = 1;
  static const int maxColumns = 8;

  static int clamp(int value) => value.clamp(minColumns, maxColumns).toInt();

  static String label(int columns) =>
      columns == 1 ? '1 column' : '$columns columns';

  /// Maps a pinch [scale] back to a column count from the [base] captured
  /// when the gesture started.
  ///
  /// One shared code path for every pinch (Files, Photos) so zooming out and
  /// in lands on the same column counts everywhere; the ratio is rounded
  /// before clamping, so a column count only changes when the rounded
  /// target actually changes.
  static int columnsFor(double base, double scale) {
    final ratio = base / scale;
    if (!ratio.isFinite) return maxColumns;
    return clamp(ratio.round());
  }
}
