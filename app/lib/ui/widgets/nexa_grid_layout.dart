/// Shared grid-density vocabulary for galleries and file browsers.
///
/// Column count is a user preference, not a screen-specific styling choice:
/// Files and Photos use the same range, labels and persistence semantics.
///
/// Density is changed by pinching the grid; there is no manual picker. An
/// accessible alternative is offered from the overflow menu as two commands
/// ("Larger tiles" / "Smaller tiles"), not as a picker.
library;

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

  /// The width of one tile for [columns] tiles across [contentWidth].
  static double tileExtent({
    required double contentWidth,
    required int columns,
    required double spacing,
  }) {
    final safeColumns = clamp(columns);
    final usable = contentWidth - spacing * (safeColumns - 1);
    return usable <= 0 ? 0 : usable / safeColumns;
  }

  /// The vertical step of one row: the tile height plus the row spacing.
  static double rowExtent({
    required double tileExtent,
    required double spacing,
    double aspectRatio = 1,
  }) {
    if (tileExtent <= 0 || aspectRatio <= 0) return 0;
    return tileExtent / aspectRatio + spacing;
  }

  /// The scroll offset that keeps the same row under [focalOffset] after the
  /// tile size changes.
  ///
  /// [contentOrigin] is where the grid starts in scroll-content coordinates
  /// (the header above it), so the row index is derived from the grid's own
  /// geometry and not from the page offset. The row under the pinch midpoint is
  /// identified before the density change and placed back at the same screen
  /// position afterwards, so the content does not jump away from the fingers.
  static double anchorOffset({
    required double offset,
    required double focalOffset,
    required double oldRowExtent,
    required double newRowExtent,
    required double maxOffset,
    double contentOrigin = 0,
  }) {
    if (!oldRowExtent.isFinite ||
        !newRowExtent.isFinite ||
        oldRowExtent <= 0 ||
        newRowExtent <= 0) {
      return offset;
    }
    final local = offset + focalOffset - contentOrigin;
    if (local <= 0) return offset.clamp(0, maxOffset).toDouble();
    final rowIndex = local / oldRowExtent;
    final target = contentOrigin + rowIndex * newRowExtent - focalOffset;
    final limit = maxOffset.isFinite && maxOffset > 0 ? maxOffset : 0;
    return target.clamp(0, limit).toDouble();
  }

  /// The offset that keeps the same *relative* position after the content
  /// height changes.
  ///
  /// Used where the grid is interleaved with section headers (the photo
  /// gallery), so a single row origin cannot be measured cheaply.
  static double scaledOffset({
    required double offset,
    required double focalOffset,
    required double oldContentExtent,
    required double newContentExtent,
    required double maxOffset,
  }) {
    if (!oldContentExtent.isFinite ||
        !newContentExtent.isFinite ||
        oldContentExtent <= 0 ||
        newContentExtent <= 0) {
      return offset;
    }
    final anchorProgress = (offset + focalOffset) / oldContentExtent;
    final target = anchorProgress * newContentExtent - focalOffset;
    final limit = maxOffset.isFinite && maxOffset > 0 ? maxOffset : 0;
    return target.clamp(0, limit).toDouble();
  }
}
