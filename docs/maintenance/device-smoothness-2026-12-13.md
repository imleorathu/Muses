# Physical-device smoothness and background artwork

## Scope

Tested the connected Redmi 23129RA5FL (`e13e023d`) with Flutter 3.50.1,
Impeller OpenGL ES and profile builds at version code 2004. The existing
installation was backed up before testing. Signing certificates match; updates
use `adb install -r`. No uninstall, data clear, reindex or preference reset was
performed.

The working tree already contained extensive glass and podcast changes. This
follow-up preserves them. Its production change is confined to
`lib/widgets/muses_cover_glow.dart`. It does not change shaders, glass settings,
geometry, animation curves or durations.

## Confirmed fix

A cover decode can complete after the Activity loses its surface. The glow
previously called `ui.Image.toByteData` immediately, even though its later
snapshot rendering already waited for `RasterSnapshots.ready`.

The glow now retains the latest decoded cover and waits for a usable surface
before requesting pixels. A pending read is shared across readiness and
lifecycle callbacks. Stale replies cannot replace a newer cover. A read already
in flight can finish while hidden, but does not start an outgoing-glow fade
there. Existing foreground drawing and fade calculations remain unchanged.

The host regression fails against the previous behavior with two readbacks
while the surface is unavailable. It passes with zero deferred-period reads,
then one read of the latest cover on return. The focused glow, surface gate and
cover store run passes all 40 tests, including existing pixel/animation checks.

The physical `cover_glow_lifecycle_test.dart` and its dedicated driver passed.
An actual loopback HTTP artwork response was released after Android reported
the Activity paused. The image decoded in that state, with zero glow pixel
readbacks. Returning the Activity produced exactly one readback and displayed
the glow. Raw results are in `build/perf/device-smoothness/glow-lifecycle.json`.
The first harness run used the default pump-driven frame policy and timed out
on return; the corrected suite uses live frames for this lifecycle check.

## Glass rendering measurements

`muses_rendering_performance_test.dart` passed both clarity scenarios on an
uninterrupted run. Each case has warmup and three measured repetitions, using
production chrome over the suite's deterministic artwork/grid fixture.

| Clarity | Scenario | Raster p50, ms | Raster p95, ms |
| --- | --- | --- | --- |
| 0.6 | Full scroll | 27.934 | 32.468 |
| 0.6 | Compact scroll | 18.842 | 22.270 |
| 0.6 | Collapse/expand | 32.589 | 69.897 |
| 0.6 | Held lens drag | 33.979 | 40.770 |
| 0.6 | Marquee | 26.675 | 31.248 |
| 1.0 | Full scroll | 18.246 | 22.038 |
| 1.0 | Compact scroll | 14.107 | 17.633 |
| 1.0 | Collapse/expand | 21.217 | 31.248 |
| 1.0 | Held lens drag | 23.571 | 29.404 |
| 1.0 | Marquee | 17.696 | 22.155 |

Raw samples and repetitions are in
`build/perf/device-smoothness/fixture-uninterrupted.json`. These are current
rendering costs, not a before/after comparison of the glow fix. The glow is not
part of that fixture. No scrolling FPS improvement is attributed to this fix.
The display reports 120 Hz in the fixture, with an 8.33 ms phase budget that
these raster measurements still exceed.

An earlier fixture run was interrupted when the phone switched applications.
Its empty-frame failures are retained in `fixture-baseline-run.log` and are not
counted as passing measurements. The uninterrupted rerun passed. CPU sampling
of actual Home scrolling was dominated by synthetic ADB pointer delivery;
accessibility inspection also raised semantics work. Those samples are not
used to claim a production Dart bottleneck.

## Limitations and artifacts

The phone was USB charging. No battery-drain reduction or energy percentage is
established. Deferring unnecessary background GPU work is a lifecycle and work
reduction fix, not proof of sustained 120 FPS or a particular battery gain.

Host compilation initially ran out of disk space. Failed test temporary files
and regenerable Flutter build caches were removed; source files, user data and
existing performance reports were preserved. The Android CLI profiler command
did not return a usable session; a direct Perfetto capture succeeded. That
trace has one dropped negative timestamp event and is not an app jank-rate
measurement.

Task logs, the original installed APK backup, screenshots and reports are in
the ignored `build/perf/device-smoothness/` directory.

## Final release and smoke check

The ordinary release build succeeded after Flutter regenerated stale plugin
registration left by integration builds. The first release attempt failed on
dev-only plugin imports; no generated Java file was edited by hand. The final
focused Dart analysis reports no issues. Formatting and diff whitespace checks
pass for the changed files.

`build/app/outputs/flutter-apk/app-release.apk` was installed successfully with
the existing certificate and version code 2004. Its SHA-256 is
`812b295328ae5466eceb5aebddcd2cc0f6ed5dde30409c53b41ee8d375a7c02e`.
The Rust APK audit passes for `arm64-v8a,armeabi-v7a`. Android retains the original
first-install timestamp of December 10; there was no uninstall or data clear.

The normal app restored Dai Dai and its artwork. Playback started, the player
expanded, playback remained active during a Home/background interval with the
foreground AudioService and notification present, and the player returned with
its artwork/glow displayed. Playback advanced from the initial native session
sample at 182,537 ms to 220,397 ms at the final pause; this span includes both
foreground and background time. The background session's unchanged anchor is
extrapolated by Android and is not a second independent position measurement.
The player minimized and the Folders page showed the same 6,067 tracks across
four top-level folders. The phone was left on Home, paused as before testing.
No crash entries were present for the final release process in the inspected
crash buffer. This is a short smoke check, not an endurance or ANR guarantee.

Visual evidence:

- [Original Home](../../build/perf/device-smoothness/original-home.png)
- [Final Home](../../build/perf/device-smoothness/final-home.png)
- [Player after background return](../../build/perf/device-smoothness/final-player.png)
- [Retained folders and tracks](../../build/perf/device-smoothness/final-folders.png)

These are functional screenshots, not synchronized pixel comparisons of an
animated scene. The existing foreground glow pixel tests passed unchanged.
