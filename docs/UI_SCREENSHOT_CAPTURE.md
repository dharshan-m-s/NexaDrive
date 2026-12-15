# UI screenshot captures

`app/test/visual_capture_test.dart` pumps the real screens into PNG files under
`app/test/captures/`. It also checks that every screen lays out without an
exception at each listed size, theme, text scale and contrast mode.

## Real fonts

In the Flutter test binding the default font draws every glyph as a filled
block. `app/test/support/real_fonts.dart` loads the Flutter SDK's bundled
Roboto and Material Icons into the test binding, so the PNGs show readable type
and real icons instead of block glyphs. It looks for the fonts under
`FLUTTER_ROOT/bin/cache/artifacts/material_fonts` and by walking up from the test
engine executable. It needs no network access.

If the font files are not on disk (for example on a minimal CI image), the test
does **not** skip. It still pumps every screen, still asserts the layout, and
still writes a PNG when `CAPTURE_UI=1` is set. That PNG uses the block test
font, so it verifies layout, spacing, shape, colour and composition but not
type. Check that test output does not warn about missing fonts before you review
typography.

## Commands

Run from `app/` (the Flutter SDK must be on `PATH`).

Generate the PNGs for visual review:

```sh
CAPTURE_UI=1 flutter test test/visual_capture_test.dart --update-goldens
```

Run the same checks in CI without writing PNGs:

```sh
flutter test
```

A normal run still builds, pumps and interacts with every captured screen, so a
layout exception or overflow fails the test. `CAPTURE_UI` only controls whether
a PNG is written. The test never silently skips a capture.

## Fixtures

- Deterministic local photo fixtures live in `app/test/fixtures/photos/`.
  They cover landscape, portrait, square and wide aspect ratios.
- The mock API serves those bytes for photo thumbnails and downloads, so
  Photos, Files thumbnails and the photo viewer render real images.
- The test binding needs a short real async window (`tester.runAsync`) for
  `Image.memory` to decode. The capture helper provides it.
- The fixture images are simple generated artwork, not user data.

## Limits

- The scanner, PDF/text viewer, audio player and video player need real plugins
  or disk I/O and are not captured.
- Captures are Flutter widget renders, not screenshots from a running phone or
  desktop build. View them as layout evidence, not as native runtime proof.
