# Muses Android source cleanup

Date: 2026-12-11. The cleanup preserves application ID `com.musesapp.muses`,
existing signing configuration, database names/migrations and user data.

## 1. Checkpoints and scope

- `8495d49`: original working changes, including the active YouTube import work,
  saved before cleanup.
- `157f5a3`: first structural cleanup checkpoint.
- `6b6dd74`: unbuilt vendored native examples/tests and obsolete repository files.
- `d6b7159`: Dart files unreachable from the application entry point.
- `6dfd777`: Android-only dependency/backend cleanup before final validation.
- `4cab422`: final database cleanup and lyrics/native-schema test repairs.

The implementation changes are in the existing repository. No history reset,
`git clean`, keystore deletion, database reset, or application uninstall was used.

## 2. Original and final source inventory

The repeatable inventory counts versioned/non-ignored source files, including
vendored sources and tests. Generated build caches and ignored localization
outputs are excluded. Source extensions are recorded in `scripts/audit_source.py`.

| Scope | Original | Final |
| --- | ---: | ---: |
| All source files | 5,411 | 4,612 |
| Application Dart (`lib/`) | 1,116 | 1,050 |
| Android source, including vendored codec sources | 1,162 | 583 |
| Rust source, including retained vendor patches | 906 | 888 |
| Unit/widget/support source (`test/`) | 1,052 | 923 |
| Integration-test source | 79 | 71 |
| Script source | 14 | 15 |

801 source files were removed and two added, giving a net reduction of 799.
This is a source-file count, not a claim that every removed file was application
runtime code. Most Android removals are unbuilt upstream samples/tests.

Generate the complete before/after path inventory with:

```sh
python3 scripts/audit_source.py --baseline 8495d49 \
  --output docs/maintenance/inventory.json
```

The generated inventory lists roles, package consumers, local Dart directives
and entry-point reachability. It is intentionally ignored rather than committed.
The final audit found no missing local Dart directives and no application Dart
files outside the entry-point graph. Reachability alone was not used as proof
for deleting native, generated or dynamically loaded code.

See [changed-files.tsv](changed-files.tsv) for every removal, modification and
relocation relative to the original checkpoint, including rename destinations.

## 3. Removed files and dead code

- Orphaned `setup_desktop.dart` and `setup_steps.dart` fragments that were no
  longer parts of the active setup screen; these caused most original errors.
- Unreferenced setup draft persistence and legacy theme-brightness wrapper.
- The detached Home CSV-import action and its private state/options. The shared
  CSV service remains where application consumers require it.
- Uncalled private startup/share/update handlers, unreachable removed-store
  navigation, unused settings destinations and permanently disabled donation
  footer code. Active settings and playback paths remain.
- Desktop FFI/native playback transports, libmpv/Windows playback decks, MPRIS,
  SMTC/taskbar integrations, exclusive desktop-output helpers and the Rust
  desktop crate, after removing their Android-inapplicable callers.
- Unreachable Dart screens/helpers, unbuilt Android compatibility helpers and
  tests whose only subject was a removed implementation or unsupported host.
- The tracked Python bytecode cache. Python caches/native build state are now
  ignored.
- Windows SignPath artifact configuration and obsolete extension/download issue
  templates; there were no active CI consumers.
- Vendored Oboe sample applications/tests and FLAC examples/tests/fuzzers that
  are disabled by the actual CMake configuration. Built codec sources, upstream
  CMake inputs, licenses and patches remain.

The file manifest distinguishes deletions from relocations. Required generated
serializers, migrations, Gradle wrapper files, asset licenses, shader inputs,
Android resources and native registration remain.

## 4. Duplicate components consolidated

Feed and locally imported podcasts now share `PodcastArtworkPlaceholder`.
The existing dimensions, theme colors, border radius and podcast glyph scale
were retained. Specialized glass panels, artwork backgrounds and player
transitions were kept where rendering or lifecycle behavior differs.

The imported-artwork build path no longer calls `File.existsSync()`. Flutter's
asynchronous image provider handles the read, with the same placeholder on
missing/deleted/invalid files. Decode sizing remains bounded to the drawn size.

## 5. Dependency changes

Removed six desktop-only direct dependencies: `dbus`, `desktop_drop`, `ffi`,
`media_kit`, `path_provider_windows`, and `smtc_windows`.

Moved `sqflite_common_ffi` from runtime to development dependencies for host
SQLite tests. Android continues to use its existing sqflite plugin and database
location. Removed the desktop-only `flutter_rust_bridge` and Apple secure-store
overrides. The unused root Cargo `muses-link` alias was removed; the mobile
crate keeps its explicit optional link dependency. Required path overrides, icon fonts, native registration packages,
Chaquopy, Media3, JNA, FFmpeg, Android audio and network integrations remain.

`flutter pub get` was run; the final lockfile reflects the configuration. No
broad package upgrade was performed. Transitive platform implementations may
still be resolved by federated Flutter plugins; they are not app host projects.

## 6. Platforms and final architecture

There were no root iOS/macOS/Windows/Linux/web application hosts to remove.
Unsupported desktop runtime implementations and the Rust desktop crate were
removed. Upstream plugin source/platform metadata remains where needed for
plugin integrity or shared imports.

The main structure is:

```text
android/                 Android host, native audio, resources, Gradle and JVM tests
lib/main.dart            Application and background-engine startup
lib/app/                 Application root, routing and theme wiring
lib/features/podcasts/   Application state, feed/import data and presentation
lib/features/radio/      Application state, data and presentation
lib/providers/           Shared library, settings and playback state
lib/services/            Shared playback, storage, indexing and native bridges
lib/screens/             Existing library/player/home/settings views and parts
lib/widgets/             Shared visual components, animations and controls
lib/theme/               Existing theme, motion and design tokens
lib/models/              Shared models and required generated serializers
lib/routes/              Existing custom transitions
lib/utils/               Shared Android/application utilities
assets/                  Existing fonts, images, shaders, licenses and data
rust_backend/            Core/mobile/network and supporting native crates
third_party/             Required engines and patched native/plugin dependencies
test/                    Unit/widget tests, fixtures and test support
integration_test/        Remaining integration harnesses
scripts/                 Generation, build, audit and release helpers
docs/maintenance/        Inventory tooling output and maintenance evidence
```

The existing shared architecture was retained where moving files would add
churn without improving ownership. No empty feature directories were created.

## 7. Important relocations

48 Dart files were initially grouped into app, podcast and radio ownership.
Examples:

- `lib/app.dart` → `lib/app/app.dart`.
- Podcast feed data → `lib/features/podcasts/data/feeds/`.
- Imported-podcast models/database/bridge → `data/imports/`.
- Podcast/radio providers → their feature's `application/` directory.
- Podcast/radio screens and widgets → their feature's `presentation/` directory.
- `youtube-dl-master/` → `third_party/youtube_dl/`.
- `caption extractor android/` → `third_party/caption_extractor/`.
- Historical implementation reports → `docs/maintenance/reports/`.

Imports, test paths, documentation and Gradle source roots were updated.

## 8. Runtime dependencies deliberately preserved

All 998 files in the two supplied extraction-engine trees remain. Their
Git-normalized contents match the original checkpoint; one extractor's working
copy uses checkout-normalized line endings. Original licenses/notices remain.
Python extractor modules may be selected dynamically and were not pruned by
ordinary import reachability.

The native `podcasty/YouTubeCaptionExtractor.kt` adapter and the supplied caption
extractor core are distinct responsibilities, not duplicate engines. Gradle
compiles the supplied core, not its standalone example application's manifest/UI.

Also retained: platform-channel names, manifest services/receivers/providers,
Android resources, R8 rules, JNI/JNA/UniFFI inputs, CMake-selected codec sources,
Rust compatibility patches, serialization output, database upgrades, localized
assets, both shaders and all required license assets.

## 9. Architecture, resource and quality changes

The Android player uses the existing playback runtime/system media session;
preview/transition decks are intentional. No new independent audio handler or
SQLite connection owner was introduced. Background work and playback services
retain their separate lifecycle responsibilities.

Database opening remains single-flight with existing WAL, busy timeout, bounded
cache and mmap settings. The no-op desktop database-factory shim was removed;
the Android database location is unchanged.

Analyzer-confirmed dead private code/imports were removed. Dart formatting was
applied. The deprecated library cache API was replaced with the equivalent
`ScrollCacheExtent.pixels(640)` distance. No analyzer exclusions or warning
suppressions were added to hide cleanup problems.

The lyrics widget test's real sidecar file reads now run through
`tester.runAsync`, fixing its fake-async stall without changing production
lyrics behavior. The native schema contract test checks the active Rust backup
writer instead of reading a deleted, unused native writer.

## 10. Validation

| Check | Result |
| --- | --- |
| `flutter clean` | Passed |
| `flutter pub get` | Passed |
| Localization generation | Passed |
| `dart format lib` | Passed |
| Fresh `flutter analyze` | No issues found |
| Python build-helper tests | 46 passed |
| Focused Flutter regression set | 73 passed |
| Full Flutter suite | Interrupted after 2,332 observed passes, 93 failures and three skips; stalled widget tests remain |
| Profile APK | BUILD_PENDING |
| Release APK | BUILD_PENDING |
| Android Gradle JVM tests | GRADLE_PENDING |

The focused set covers podcast models/storage/automatic import UI, RSS parsing,
repository/download handling, radio state, lyrics save/error behavior and active
native database schema contracts. The failed/full-suite result is **not** a
passing release gate. See [flutter-test-failures.txt](flutter-test-failures.txt).
The interrupted Flutter runner can return exit code zero during shutdown; the
recorded interruption and observed failures take precedence.

Builds use the existing Gradle configuration and supported ARM64/ARMv7 targets.
A complete Homebrew JDK 25 was selected for the build process without committing
machine-specific Java paths. The original baseline APK attempts failed because
an editor JDK without `jlink` was selected. Host Python 3.11 bytecode compilation
was unavailable; Chaquopy's warning is recorded rather than suppressed.

## 11. Physical Android verification

DEVICE_VERIFICATION_PENDING

## 12. Remaining technical debt and limits

- A clean analyzer and successful APK build do not establish complete feature,
  performance, battery or Bluetooth certification.
- The retained test suite contains obsolete desktop/settings expectations and
  widget failures. Actual final totals and failed test names are reported below
  rather than hidden by deleting failing tests.
- Shared files can still have historical platform names where mobile code uses
  their visual helpers. Renaming them all was avoided to limit import churn.
- Some shared screens/services remain large but already use logical `part`
  files. A complete rewrite would add behavior risk beyond maintenance.
- Installed Flutter is 3.50.2; `.fvmrc` remains pinned to 3.50.1. Direct builds
  validate the installed SDK, not the unavailable pinned patch. The production
  helper deliberately enforces the pin.
- Any remaining plugin KGP warning is recorded in the build evidence; native
  plugins were not broadly upgraded during cleanup.
- No exhaustive allocation/GPU/battery profiling was performed. Only confirmed
  synchronous artwork IO and dead/platform-specific paths were changed.

## 13. Final artifacts and evidence

FINAL_ARTIFACTS_PENDING
