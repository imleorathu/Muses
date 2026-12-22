# Full-refraction menu follow-up

Status: unresolved. No experimental production change was retained.

The user required the existing UI, full refraction, material, curves and timing
to stay intact. This follow-up used the connected Redmi 23129RA5FL (`e13e023d`)
in profile mode at 1080 x 2400, DPR 2.75, reported 120 Hz. Thermal status was 0
at the recorded checkpoints. Engine raster phase times are not displayed FPS.

## What the trace establishes

`build/perf/menu-transition/baseline-trace.json` includes Dart/engine timelines
for tinted dark/light anchored menus. The longest raster draws were about
112/115 ms. In the worst dark frame, `SurfaceFrame::Submit` occupied 111 ms,
while `SurfaceFrame::Encode` occupied 3 ms. Dart builds were usually about 2 ms.
This points to GPU submission/completion, not the Dart animation controller,
as the dominant stall in that frame. Trace collection required `--no-dds`.

The earlier 100 ms menu number described the tinted fixture. The actual player
menu uses `clearGlass: true` (`muses_player_actions_sheet.dart`). Tests now cover
both materials in both appearances. Their costs must be reported separately.

A diagnostic that made the frost cloud fully opaque bypassed the ghost sampling
while keeping its native frost passes. For tinted dark glass, original/cloud-only
raster p95 was 102.197/49.087 ms. That diagnostic changes appearance and was
removed. It is evidence about the source of cost, not a fix.

## Rejected experiments

- A bounded menu render pass did not give a consistent gain and changed pixels
  at the test pose. It was removed.
- A fully unrolled 33-tap frost shader preserved tap count and order but worsened
  the measured peaks on this driver. It was removed.
- Scalar selection instead of dynamic weight arrays also worsened peaks. It was
  removed. These shader experiments did not establish visual parity; the pose
  comparisons also need to account for geometry settling before any future use.
- A proposed weighted-backdrop shortcut was abandoned before device testing.
  The sharp rows use `frostWeight`, while the ghost uses the distinct
  `blurWeight`; treating those weights as interchangeable is invalid.

The eight production files touched by experiments were compared against their
saved starting bytes and matched exactly after restoration. Existing workspace
changes and the earlier Settings fix were preserved. All experimental shader
assets and diagnostic switches were removed.

## Retained test improvement

`muses_menu_presentation_test.dart` now exercises tinted and clear menus in light
and dark themes, at clarity 1 with refraction forced on. Opening waits 1000 ms
rather than 450 ms, so measurement and settled screenshots cover the complete
opening. This only changes the test wait, not application animation timing.
Screenshots include the material in their filenames, and reports include
`clear_glass`. The opening-width assertion fixed in the previous investigation
still checks the animated glass against the resting content width.

Local evidence is in the ignored `build/perf/menu-transition/` directory.

## Final confirmation

All four material/appearance scenarios passed (five tests including teardown)
with the original production renderer restored. `final-baseline.json` contains
these raster phase times in milliseconds:

| Menu | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| dark tinted | 29.428 | 110.534 | 119.424 |
| dark clear | 23.976 | 43.273 | 66.191 |
| light tinted | 33.464 | 113.598 | 127.151 |
| light clear | 22.052 | 42.708 | 78.135 |

The longer complete-opening window differs from the earlier 450 ms stress
window, so these figures should not be treated as a before/after improvement.
Neither menu material meets a consistent 60 or 120 Hz frame budget here.
`final-analyze.log` records full Flutter analysis passing with no issues. The
55 focused menu/strip host tests passed earlier in this investigation; the
rejected experimental production files were subsequently restored.

The normal release APK from the preceding Settings fix was restored successfully by
update-in-place, not rebuilt from experimental source. Its SHA-256 is
`c0ea451da6974e3276a610749f19e7f247e0b0bd5bea03978c81e3fe6109dfaf`.
The source and data-preservation checks are recorded alongside the local logs.

The restored app opened Home with Dai Dai still paused (the Play action was
present). The inspection helper was stopped. Recent inspected logcat contained
no Flutter error or fatal exception.
