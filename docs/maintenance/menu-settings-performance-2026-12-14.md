# Settings and anchored-menu device investigation

Measured on 2026-12-14 (Asia/Colombo), Redmi 23129RA5FL, Android device
`e13e023d`, 1080 x 2400, DPR 2.75, reported refresh 120 Hz. Flutter profile
build 2004 used the existing application ID and signing identity. Installations
used update-in-place; no application data was cleared.

## Retained change

A settled opaque Muses page sheet registers a screen-space paint cutoff with
`PlayerUnderlay`. Painting remains live above the sheet's rounded corners plus
a 64 logical-pixel sampling margin. Fully hidden content below that point is
clipped. Layout, state, animations, snapshots and tickers retain their behavior.
The cutoff is released before route motion and on disposal. This applies to all
Muses page sheets, including Settings; Material pages are unchanged.

No UI, glass material, refraction, shader formulas, resolution, animation curves
or animation durations were changed by this investigation. Earlier workspace
changes are separate from this patch.

## Controlled Settings results

The production Appearance, Playback and Lyrics pages were opened in their real
sheet over a deterministic gradient with two full-refraction glass panels.
Clarity was 1. Original and clipped painting used the same scrolling to the
actual end and back, twice per measurement. Thermal status remained 0 in the
final run. Values below are engine raster phase milliseconds, not displayed FPS.

| Page | Original median | Clipped median | Original p95 | Clipped p95 | Median reduction |
| --- | ---: | ---: | ---: | ---: | ---: |
| Appearance | 52.137 | 25.521 | 69.315 | 42.395 | 51.1% |
| Playback | 49.926 | 25.447 | 54.899 | 30.154 | 49.0% |
| Lyrics | 50.858 | 26.666 | 56.393 | 31.471 | 47.6% |

Each page's full viewport raw RGBA comparison required and observed zero changed
bytes with clipping enabled/disabled. This demonstrates parity for these fixed
fixtures, not every possible backdrop. The additional sheet lifecycle widget
test verifies full painting during opening and closing and clipping at rest.

Other Settings categories and arbitrary content were not timed by this suite.
The fixture does not toggle settings, modify a library, or test every option's
side effects. Reduced hidden GPU work is relevant to energy use, but no battery
life or energy measurements were taken. At roughly 25-27 ms median raster time,
these pages still exceed the 60/120 Hz frame budgets on this device.

## Anchored-menu experiment rejected

A conservative geometry interior fill was tested at original resolution. It
used exactly the geometry shader's flat-interior output and left curved edges
and full optical processing unchanged. Raw RGBA comparisons at route progress
0.25, 0.6 and 1.0 yielded zero changed bytes in both appearances.

Earlier thermally throttled results suggested a dark-menu improvement. The cool
interleaved run did not reproduce a consistent gain: dark original/experimental
medians were 17.887/30.247 ms and 29.638/21.963 ms; p95 remained approximately
100-104 ms. Light glass stayed on the original path in that final experiment.
The experimental production path and its helper were removed. The three-dot
menu transition remains an unresolved GPU performance limitation; no claim of
smooth 60 or 120 Hz motion is supported by these results.

## Evidence and checks

Ignored local artifacts are under `build/perf/menu-settings/`:

- `cooled.json` and `cooled-run.log`: final five device scenarios passed,
  including pixel assertions (six tests with teardown).
- `interleaved.json`, `verified.json`: earlier experiments, affected by thermal
  status 3; not used as final performance evidence.
- `final-focused-serial.log`: 91 focused host tests passed before the rejected
  geometry experiment was removed. After removal, `retained-tests.log` records all 89 retained-change tests passing.
- `retained-analyze.log`: final full Flutter analysis passed with no issues.
- `retained-release-build.log` and `release-install.log`: normal release build
  2004 built and installed in place successfully. APK backend/ABI audit passed
  for Rust, arm64-v8a and armeabi-v7a. Signing certificate matched the installed
  original. Release APK SHA-256:
  `c0ea451da6974e3276a610749f19e7f247e0b0bd5bea03978c81e3fe6109dfaf`.
- `final-regressions.log`: 137 passed and one existing Material morph assertion
  failed (`filterQuality`, `test/now_playing_route_test.dart:507`).
  `material-baseline-test.log` reproduces that failure with both production
  underlay/sheet files restored to HEAD. That unrelated route/test was unchanged.

Use `integration_test/menu_settings_performance_test.dart` with the documented
performance driver, profile mode and `--keep-app-running` to reproduce retained
menu/Settings coverage. The retained menu suite measures original full glass;
the experimental paired menu comparisons exist only in the archived reports.

## Installed-release smoke check

The normal release opened Appearance, Playback, Lyrics, Podcasts and audiobooks,
Storage & Cache, About and the player's three-dot menu. Appearance, Playback and
Lyrics were scrolled manually without changing their switches/sliders. The Local
Library action opened Android's folder picker; it was exited without selecting a
folder. Manual navigation provides functional coverage only, not frame timing.
`release-appearance.png` and `release-menu.png` were visually inspected. No
Flutter error or fatal exception appeared in the inspected recent logcat window.
The Folders screen still reported 4 folders and 6067 tracks. Dai Dai remained
paused. The device was returned to Home and the inspection helper was stopped.
