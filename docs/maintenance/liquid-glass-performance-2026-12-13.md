# Android Liquid Glass performance investigation

## Scope and checkpoint

The user requested measurements on the connected physical Android device before
performance changes, while preserving refraction, blur, reflections, geometry,
animation curves and durations, playback, signing identity and user data.

Git checkpoint: `refs/checkpoints/liquid-glass-20261212T201239Z`, commit
`0dbc1c74986bf098e76e1523f6bb3e0ce371a77e`. The checkpoint includes existing
tracked changes and untracked source files. It was created through a temporary
Git index; the working branch, normal index and working files were not reset.

Raw artifacts are in the ignored directory `build/perf/liquid-glass-baseline/`.
The installed APK was copied to `installed-baseline.apk` before updates.

## Environment

- Physical Redmi 23129RA5FL, device `e13e023d`, Android 15, API 35, ARM64.
- GPU: Qualcomm Adreno 610, OpenGL ES 3.2, driver V@0615.91,
  GIT@a63fb93269, I16b8254a37, driver date 2024-08-27.
- Flutter runtime log confirms **Impeller OpenGLES**. Android HWUI's separate
  `gfxinfo` pipeline label, `Skia (OpenGL)`, does not identify Flutter's backend.
- Display supports 120 Hz. No display mode or animation scale was lowered.
- System Flutter is 3.50.2. Repository pin is 3.50.1; FVM installed that SDK,
  Dart 3.14.0 and its matching engine for reproducible builds. The documented
  semantics geometry SDK patch was applied with `prepare_flutter_sdk.dart`.
- Android SDK 37 and complete Homebrew OpenJDK 25 are installed.
- Initial Gradle launches selected VS Code's JRE 25, which lacks `jlink`.
  Stopping the matching idle Gradle daemon and starting with the full JDK
  corrected daemon selection without editing signing or tracked build settings.
- The installed APK and the existing local profile APK have the same signing
  certificate SHA-256: `1ce510b68ccadca4c6abd489bd373e0c5826d79a096c29274c9b294d1d9d4b2b`.
- Android Studio is not running. Android CLI and direct Perfetto/ADB collection
  are available; an Android Studio Profiler session is not claimed.

## Initial installed-application observations

These observations precede application edits. The installed release is not a
controlled comparison against a newly compiled profile build.

| Measurement | Observed result | Interpretation |
| --- | --- | --- |
| Warm Activity launch | 496 ms | `am start -W`; does not establish Dart readiness |
| Three process-cold launches | 1,249 / 991 / 978 ms | Median 991 ms; OS caches were not cleared |
| Liquid Glass initialization | 9 / 3 / 6 ms | One start/completion pair per new process |
| Memory after cold launches | PSS 216,819 kB, RSS 343,712 kB | Single snapshot, not a leak or long-session comparison |
| Fresh Android `gfxinfo` during Flutter scrolling | 0 frames | Cannot derive Flutter FPS or dropped frames from it |

The previous minute-long shader initialization freeze did not reproduce during
these launches. Existing vendor patches already address excessive blended-SDF
compiler input and duplicate `FragmentProgram` loads. Their benefit is prior
work, not a new optimization from this investigation.

A 20-second Perfetto capture of repeated Home scrolling recorded:

- Raster thread CPU running time: 5,616.0 ms.
- Application main thread CPU running time: 4,219.1 ms. This is a scheduling
  measurement, not a Dart UI-frame duration measurement.
- 513 raster-thread `eglSwapBuffers` slices: mean 31.31 ms, maximum 51.61 ms.
- 513 GPU-completion wait slices: mean 38.71 ms, maximum 71.66 ms. These waits
  overlap other work and must not be added to raster/UI frame times.

The trace also contains a MIUI security-center floating window and substantial
SurfaceFlinger deadline misses. It reports 182 dropped negative-timestamp
events, and its FrameTimeline data does not contain Muses application frames.
Consequently it establishes rendering/presentation pressure, but it does not
justify attributing all delay to the glass shader or reporting an app jank rate.

Screenshots include `home.png`, `library-settled.png`, `albums.png` and
`player.png`. Some other captures intentionally include transitions; those must
not be used for pixel comparisons with settled screens.

## Instrumentation

`CORE_BACKEND_STARTUP_BENCHMARK` previously instantiated an empty benchmark
stub. It now logs `MUSES_STARTUP_METRICS` after the first rasterized Flutter
frame, measuring elapsed time since entry to Dart `main`. This is separate
from Android process/Activity launch time. The existing
`MUSES_FRAME_DIAGNOSTICS` flag records engine UI/raster phase timings and RSS.
Both diagnostics are opt-in; ordinary builds do not enable them.

## Confirmed lifecycle defect and candidate change

An attached `Offstage` glass subtree remained registered in its enclosing
`GlassBackdropGroup`. Hiding it does not call render-object `detach`. A retained
Pass-1 layer or rectangle could therefore survive while its normal paint was
hidden. The controlled fixture reports four members in compact mode although
only the mini-player and two capsules are visible.

The candidate prunes offstage membership before group painting and before a
member resolves sharing. It removes retained hoists through the existing group
owner. A deferred repaint marks the retained hidden member dirty so it rejoins
when shown. No widget state, shader, optical parameter, geometry, animation
curve or duration is replaced.

Three host regression tests verify release, restoration with the same render
object, and preservation of a visible sibling. Two fail against a controlled
baseline with cleanup disabled; all three pass with cleanup enabled. The
broader focused glass run passes all 85 tests.

## Controlled physical-device measurements

`muses_rendering_performance_test.dart` uses production chrome and mini-player
over a deterministic 2,000-item grid with 24 generated covers. Each scenario has
one warmup and three measured repetitions. Scrolling uses the existing
`ScrollController` probe; ADB swipe CPU profiles were dominated by synthetic
pointer delivery and are not used as representative UI CPU profiles.

Matched profile APKs use Flutter 3.50.1, version code 2004, identical fixture
flags and the existing signing key. The baseline build temporarily used a
no-op cleanup method; the candidate source was restored immediately afterward.
`controlled-baseline-report.json` and `candidate-report.json` retain raw samples
and each repetition. Both device suites passed.

| Clarity | Scenario | UI p95 before/after, ms | Raster p50 before/after, ms | Raster p95 before/after, ms |
| --- | --- | --- | --- | --- |
| 0.6 | Full scrolling | 4.291 / 4.254 | 42.443 / 42.419 | 50.071 / 54.187 |
| 0.6 | Compact scrolling | 3.257 / 3.503 | 31.634 / 32.895 | 38.292 / 41.258 |
| 0.6 | Collapse/expand | 7.800 / 8.061 | 61.700 / 65.368 | 76.765 / 79.145 |
| 0.6 | Held lens drag | 4.942 / 4.363 | 57.400 / 57.870 | 64.148 / 65.835 |
| 0.6 | Marquee | 2.147 / 2.134 | 41.522 / 41.520 | 46.888 / 47.527 |
| 1.0 | Full scrolling | 3.461 / 3.926 | 34.512 / 38.492 | 41.000 / 55.401 |
| 1.0 | Compact scrolling | 3.375 / 3.126 | 26.780 / 27.334 | 32.074 / 33.394 |
| 1.0 | Collapse/expand | 6.489 / 8.501 | 44.484 / 48.025 | 56.272 / 63.640 |
| 1.0 | Held lens drag | 4.817 / 4.948 | 47.999 / 52.356 | 53.443 / 61.312 |
| 1.0 | Marquee | 1.934 / 1.606 | 33.175 / 36.136 | 38.083 / 41.730 |

This first matched run **does not establish an FPS improvement**. Raster work
remains above the 16.67/11.11/8.33 ms reference budgets. The later candidate run
also contains slower samples, so the lifecycle cleanup is not being presented
as a fix for the principal raster bottleneck. Thermal status was zero during
the runs, but this personal device also runs other services and a system
floating overlay; it is not an isolated performance laboratory.

Four settled screenshot pairs match exactly across 2,419,200 application pixels
per pair (rows 100 through 2339). These cover full and compact chrome at clarity
0.6 and 1.0 in the dark fixture. Every pair has zero changed pixels and maximum
RGB difference zero. Captures waited 1.2 seconds after the diagnostic marker,
outside measured windows, to let the existing spring settle. Earlier compact
captures taken during motion were unsuitable for comparison.

The evidence is `settled-pixel-comparison.json`,
`baseline-settled-pose-{0-full,1-compact,2-full,3-compact}.png` and the matching
`candidate-settled-pose-*.png` files. This proves equivalence for those four
poses, not every screen or intermediate animation frame. Refraction, blur,
reflection, clarity and geometry parameters remain unchanged. No new clarity
improvement is claimed: changing optics would conflict with the exact-output
constraint of this optimization.

## Matched startup and memory measurements

Main-application profile builds used identical instrumentation and build number.
Each had one excluded post-install warmup, then three process-cold launches.
OS caches and application data were retained.

| Measurement | Before | After |
| --- | --- | --- |
| Android Activity launch, ms | 2,395 / 2,427 / 2,364 | 2,400 / 2,320 / 2,579 |
| Median Android Activity launch, ms | 2,395 | 2,400 |
| Dart entry to first raster, ms | 258.763 / 330.682 / 319.813 | 282.516 / 297.224 / 341.037 |
| Median Dart entry to first raster, ms | 319.813 | 297.224 |
| One post-startup PSS snapshot, kB | 294,747 | 312,341 |
| One post-startup RSS snapshot, kB | 418,408 | 436,976 |

The startup ranges overlap and sample counts are small. No material startup or
RAM improvement is established. Activity launch and Dart first-raster values
measure different intervals and must not be added. A foreground return was
HOT, 196 ms. No minute-long startup freeze reproduced. Neither a sustained
memory-leak test nor a battery-energy comparison was completed.

## Validation status

Initial `flutter analyze` found one informational braces lint in the existing
`player_lyrics_word_sweep.dart` changes. Adding the braces preserves behavior;
the subsequent analyzer run reports no issues.

The full Flutter suite failed before functional optimizations. After roughly
29 minutes, its last progress counter was 8,835 passed, 11 skipped and 270
failed. Multiple host tests timed out. A paging test also spun indefinitely
while waiting for 1,000 albums after `hasMore` had become false at 500 rows.
The stalled worker and remaining test command were stopped. This was not a
completed passing suite, regardless of the interrupted process exit code.

A progress assertion now makes that existing paging expectation fail in about
one second with `hasMore=false, error=null`, preserving its original 1,000-row
assertion rather than weakening it or changing production paging behavior.
The fixture/query expectation and other broad-suite failures remain unresolved.

The final analyzer run reports no issues. Formatting checks pass for the five
changed Dart files. The focused glass command passes 85 tests, including the
three new lifecycle regressions. Both controlled rendering integration suites
pass. Profile and release APK builds completed; a release rebuild ran
sequentially after concurrent Flutter commands raced over generated plugin
registration. No generated plugin source was edited by hand.

## Physical application coverage

These are functional observations, not claims that every interaction meets a
frame budget. The controlled fixture above supplies the frame measurements.

- Home and Library scroll commands completed against the actual ScrollView.
  An earlier generic selector targeted the mini-player; those commands are not
  counted as list-scroll evidence.
- Albums, Artists, Genres, Playlists and Folders opened. Album and artist lists
  completed repeated down/up scrolling with real artwork.
- The device library reports 6,067 tracks. The music folder includes an English
  branch with 2,790 tracks and a Tamil branch with 2,274 tracks. No reindex,
  database reset or SAF grant removal was used.
- The album Sort Results glass bottom sheet opened and dismissed.
- Search opened, accepted `Tame` and submitted. It returned the existing
  connection/retry error UI instead of results. Search result scrolling is
  therefore unverified; the underlying failure was not diagnosed as a
  performance defect or changed here.
- Music playback continued across navigation, full-player expansion/minimizing,
  Home backgrounding and foreground return. The foreground AudioService and
  notification remained active. The queue advanced naturally between tracks.
- Radio and Podcasts opened with their existing content. An already imported
  podcast played and expanded into the full podcast player. No new import or
  download was needed for this check. After a measured 64-second background
  interval, the player returned from 1:04:02 to 1:05:11 and remained playing.
  The HOT foreground launch took 260 ms. The short background CPU samples
  reported 2.0% and 1.5% of one CPU core; they are not a battery comparison.
- Muses light mode rendered Home, Settings, Radio, Podcasts and the podcast
  player. Dark-mode screenshots cover the main library and music player. The
  original System theme selection is restored before final installation.
- Appearance shows original Blue accent, 100% clarity, glass outlines enabled,
  Hero animations enabled, 100% animation speed, forced blur enabled and Liquid
  Glass refraction enabled. These optical and animation settings were preserved.

The current source locks style to Muses (`theme_settings.dart`); no Material
style selector is exposed. Material behavior is covered only by applicable
host tests, not a physical-device style switch. The final navigation helper's
Library assertion failed because its ambiguous Folders selector selected the
bottom Folders tab; Android Back then correctly returned Home. This is a test
selector limitation, not evidence of a navigation hang.

No application ANR or crash appeared in the inspected crash buffer or retained
exit records during these checks. Exit records show deliberate force stops and
package updates used by profiling. Absence from retained logs does not prove
the application can never hang. Main-thread database contention, duplicate
workers, stream leaks and a long startup hang were not reproduced or established
as causes. The host paging-test loop is a separate test defect.

Long endurance playback, new podcast imports, live indexing, systematic rapid
navigation across every route and battery drain remain unverified. Android
Studio Profiler was unavailable. A DevTools server started, but browser access
failed; direct VM-service timeline/CPU profiling and Perfetto were used instead.
The available Android FrameTimeline/gfxinfo data cannot provide a reliable
Muses dropped-frame count. Frame phase durations above remain the valid result.

## Files changed by this investigation

Pre-existing dirty and untracked work remains intact. These are the focused
changes added here, not the complete dirty-tree list:

1. `lib/main.dart`: implement the existing opt-in first-raster benchmark stub.
2. `lib/widgets/player_lyrics_word_sweep.dart`: braces-only analyzer correction.
3. `third_party/liquid_glass_widgets/lib/src/renderer/glass_backdrop_group_boundary.dart`:
   release hidden membership and retained frost; dirty retained members for reuse.
4. `third_party/liquid_glass_widgets/lib/src/engine/liquid_glass_layer.dart`:
   prune hidden peers before resolving backdrop sharing.
5. `test/glass_backdrop_group_lifecycle_test.dart`: three lifecycle regressions.
6. `test/library_browse_sqlite_paging_test.dart`: fail on no progress instead of
   spinning forever; the existing fixture mismatch remains a failing assertion.
7. `integration_test/muses_rendering_performance_test.dart`: optional group
   diagnostics and an untimed screenshot opportunity.
8. `third_party/liquid_glass_widgets/MUSES_PATCHES.md`: document the vendor fix.
9. `docs/maintenance/liquid-glass-performance-2026-12-13.md`: this evidence report.

## Remaining performance work

The requested smoothness objective remains unmet on Adreno 610 with full
refraction. Raster p50 spans 26.780 to 65.368 ms across the matched cases; UI
p95 remains much lower. The hidden-member fix is valid lifecycle cleanup, but
does not establish reduced full-screen copies or shader cost on this device.
Further work needs GPU-pass attribution and repeated interleaved runs under
equivalent background conditions. It must preserve the existing shader output.
No shader simplification, lower refresh rate, blur replacement, animation
removal or cache-limit guess was introduced to manufacture an improvement.

## Release artifact and data preservation

Final APK: `build/app/outputs/flutter-apk/app-release.apk`. A matching copy is
`build/perf/liquid-glass-baseline/candidate-release.apk`. The APK SHA-256 is
`3233e62a70bc34c587d93975c554d58d85ba0dc28e785d010ae6c8a24e0be3a2`.

The Rust backend APK audit passed for `arm64-v8a,armeabi-v7a`. The release
certificate matches the originally installed APK. Application ID and signing
configuration were not changed. Version code is 2004 because the installed
baseline was 2003; the source version would otherwise be rejected as a
downgrade. No uninstall or data-clear operation was used.

`adb install -r` returned Success. The installed package is the ordinary release
without the profile diagnostic flags. Android reports first installation still
`2026-12-10 15:03:55`; the final update is `2026-12-13 03:00:25` in the device's
local time. The final release process-cold launch took 2,053 ms; this single
post-update release observation is not compared with the profile medians.
Playback restored paused with the imported podcast position retained. Muses
System mode and the original glass/animation settings were restored.
The final release Folders screen still reports 6,067 tracks and the same four
top-level folders. This verifies retained library access after the update,
without claiming a byte-for-byte audit of every persisted database or setting.

### Screenshot evidence

All paths below are local artifacts in the ignored performance directory:

| Check | Before | After |
| --- | --- | --- |
| Full chrome, clarity 0.6 | [Baseline](../../build/perf/liquid-glass-baseline/baseline-settled-pose-0-full.png) | [Candidate](../../build/perf/liquid-glass-baseline/candidate-settled-pose-0-full.png) |
| Compact chrome, clarity 0.6 | [Baseline](../../build/perf/liquid-glass-baseline/baseline-settled-pose-1-compact.png) | [Candidate](../../build/perf/liquid-glass-baseline/candidate-settled-pose-1-compact.png) |
| Full chrome, clarity 1.0 | [Baseline](../../build/perf/liquid-glass-baseline/baseline-settled-pose-2-full.png) | [Candidate](../../build/perf/liquid-glass-baseline/candidate-settled-pose-2-full.png) |
| Compact chrome, clarity 1.0 | [Baseline](../../build/perf/liquid-glass-baseline/baseline-settled-pose-3-compact.png) | [Candidate](../../build/perf/liquid-glass-baseline/candidate-settled-pose-3-compact.png) |

Additional physical screenshots show [light Home](../../build/perf/liquid-glass-baseline/after-home-light.png),
[light Radio](../../build/perf/liquid-glass-baseline/after-radio-light.png),
[podcast player](../../build/perf/liquid-glass-baseline/after-podcast-full-light.png),
[music player after background return](../../build/perf/liquid-glass-baseline/after-music-player-return.png)
and the [glass sort sheet](../../build/perf/liquid-glass-baseline/after-sort-sheet.png).
These additional screenshots document exercised UI; they are not paired pixel
comparisons.

## Follow-up: cheaper shader at rest and bottom-bar render pass

The two changes are described in `third_party/liquid_glass_widgets/MUSES_PATCHES.md`
("Render shader variants for glass at rest" and "Backdrop strip"). No animation,
curve, duration, geometry or optical parameter was changed.

Raster time, p50, profile build of the performance fixture on the same phone with
Impeller OpenGL ES. Two values are two runs:

| Chrome | Before | After |
| --- | --- | --- |
| Full, clarity 1.0 | 36.9 / 36.5 ms | 21.2 / 20.2 ms |
| Compact, clarity 1.0 | 27.8 / 26.3 ms | 16.3 / 16.1 ms |
| Full, clarity 0.6 | 43.6 / 44.0 ms | 28.5 / 29.5 ms |
| Compact, clarity 0.6 | 31.8 / 30.5 ms | 21.5 / 19.2 ms |
| Bar collapse and expand, clarity 1.0 | 52.5 ms | 23.8 ms |
| Held lens drag, clarity 1.0 | 53 ms | 26 to 28 ms |
| Marquee title, clarity 1.0 | 37 ms | 19.6 ms |

Settled screenshots are not bit-identical. The largest channel difference was 2 of
255 at clarity 1.0. At clarity 0.6 it was 4 (full) and 7 (compact, 75 pixels above 2).

The real application was measured after the change only, as a release build with
`MUSES_FRAME_DIAGNOSTICS`. Raster p50 was 14 to 17 ms in most Home scrolling
windows, 7 to 11 ms while opening and closing the player (p95 37 to 53 ms) and 31
to 38 ms during repeated tab switches (p95 47 to 60 ms). This display runs at
120 Hz, so its 8.3 ms budget is still exceeded whenever glass is on screen and
moving.

Not measured or checked on the device: light mode, a page whose own filters reach
the bar, and screenshots of frames in the middle of the bar's fold.
