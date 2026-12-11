# Muses

Muses is a standalone Android music player built with Flutter, Kotlin, Rust,
Media3 and Oboe. It supports a local music library, folders, albums, artists,
genres, playlists, favourites, synchronized lyrics, radio and podcasts. The
application ID is `com.musesapp.muses`; preserve it and the existing signing key
when updating an installed application.

## Setup

Use the Flutter version in [.fvmrc](.fvmrc). Android builds require a **complete
JDK 25** (including `javac` and `jlink`), Android SDK platform 37, NDK
`30.0.16248370`, CMake `4.1.2`, and the Rust toolchains used by
[scripts/build_rust_backend.sh](scripts/build_rust_backend.sh). Gradle's daemon
criteria also select Java 25; an editor's embedded JRE is insufficient.
Machine paths belong in ignored `android/local.properties` or local tooling
configuration, not committed Gradle files.

```sh
flutter pub get
dart scripts/prepare_flutter_sdk.dart
dart scripts/gen_l10n.dart
flutter analyze
flutter test
```

Localization classes are generated from `lib/l10n/arb/` and intentionally
ignored. Checked-in JSON serializers (`*.g.dart`) remain required source;
regenerate them after changing annotated models with
`dart run build_runner build --delete-conflicting-outputs`.

## Project layout

```text
android/                         Android host, manifests, resources and Gradle wrapper
  app/src/main/kotlin/com/musesapp/muses/
    podcasty/                    URL analysis, downloads and caption integration
  app/src/main/python/           Chaquopy adapter for youtube-dl
  app/src/main/cpp/              Native audio and pinned codec sources
  app/src/rust/kotlin/           Rust channel dispatch and native data jobs
lib/
  main.dart                      Foreground/background Flutter startup
  app/app.dart                   App root, GoRouter routes and theme wiring
  features/
    podcasts/
      application/               Feed and imported-podcast Riverpod state
      data/feeds/                RSS/Atom, directory, downloads, repository and SQLite
      data/imports/              Imported episode models, SQLite and platform bridge
      presentation/screens/      Podcast pages and settings
      presentation/widgets/      Shelves, artwork, import sheet and episode controls
    radio/
      application/               Station state
      data/                      Directory, stations and SQLite
      presentation/              Radio tab, screens and widgets
  controllers/                   Existing application actions
  providers/                     Shared settings, library and playback state
  models/                        Shared models and generated serializers
  services/                      Shared playback, storage, indexing and native bridge
  screens/                       Existing home, library, player and settings screens
  widgets/                       Shared controls, artwork, glass and animation components
  theme/                         Design tokens, motion and themes
  utils/                         Shared utilities and platform guards
  routes/                        Custom page transitions
  l10n/                          Translation sources and generated localizations
assets/                          Images, fonts, shaders, licenses and romanization data
rust_backend/                    Core, mobile, network and supporting native crates
third_party/
  youtube_dl/                    Supplied youtube-dl source and original notices
  caption_extractor/             Supplied caption extractor source and notices
  audio_service/                 Patched media session plugin
  audioplayers_android/          Patched Android playback plugin
  ffmpeg_kit_flutter_new_audio/   Audio conversion plugin
  muses_discord/                 Optional native presence integration
  …                              Other pinned native dependencies
scripts/                         Build, generation and artifact verification tools
test/                            Unit/widget tests, support code and fixtures
integration_test/                Existing integration tests and device harnesses
docs/maintenance/                Source inventory, cleanup evidence and limitations
```

Only Android has an application host. Desktop playback backends, the Rust
desktop crate and desktop-only direct dependencies have been removed. Shared
widgets and vendored packages may retain platform names or compatibility code
where Android imports or native registration still require them. A
`desktop` filename alone is not evidence that a file can be deleted. Gradle
injects `MUSES_MOBILE=true` for Android AOT compilation.

## Playback and library architecture

`music_player_runtime.dart` owns the app playback runtime and system media
session. `music_player_provider.dart` exposes that state to the player,
mini-player, library and podcast UI. `music_player_service.dart` and its `part`
files manage queueing, restoration, artwork, formats, gapless playback and
other playback responsibilities. Android uses Media3 through platform channels;
Oboe/USB and Cast decks handle their respective outputs. Preview or transition
decks are intentional; features must reuse the runtime rather than creating
another application audio handler.

`audio_service` owns Android background playback, media notifications and media
button/Bluetooth dispatch. `audio_session` coordinates audio focus and routing.
Keep manifest service/receiver entries and R8 rules together with their native
implementations. `BackgroundWorkService` supports ongoing library/background
work and is separate from the playback service.

`local_library_provider.dart`, `library_database.dart`, the `platform_bridge`
service and its parts coordinate indexing. Android's `MainActivitySaf*` and
`Saf*` helpers handle Storage Access Framework grants, incremental scans,
checkpoints and metadata access; Rust performs core media/data jobs. Preserve
persisted URI grants and database migrations when changing this boundary.

## Podcast and YouTube integration

Feed subscriptions and YouTube imports are distinct workflows:

- `features/podcasts/data/feeds/` parses RSS/Atom, fetches directory metadata,
  refreshes subscriptions, manages feed downloads and stores progress.
- `features/podcasts/data/imports/` stores imported episodes and communicates
  with `com.musesapp.muses/podcasty` and `podcasty_progress` channels.
- Native `podcasty/PodcastUrlDetector.kt` classifies input;
  `YouTubeAudioStreamResolver.kt` resolves streams through the Chaquopy Python
  adapter and the supplied `third_party/youtube_dl` engine.
- `PodcastDownloadEngine.kt` downloads audio, processes artwork and publishes
  import results. `YouTubeCaptionExtractor.kt` adapts the supplied caption
  extractor core. Gradle includes **only its core Kotlin source directory**,
  not the standalone example application's UI or manifest.
- Imported episodes retain local audio, square artwork and caption paths.
  The import provider updates the library and uses the existing playback
  controller for automatic playback. Existing caption parsing and word timing
  feed the full-screen player's synchronized lyrics presentation.

The native wrapper and upstream caption extractor have different roles; keep
both. Python extractors may be selected dynamically by youtube-dl's registry,
so ordinary Dart/Kotlin import searches cannot establish that they are unused.
Do not create another downloader or caption engine for a new UI entry point.

## Persistence

Android SQLite initialization is shared through `services/sqlite_helpers.dart`, with
single-flight connection owners, WAL, busy timeouts and bounded memory settings.
Schemas and migrations remain with their database implementations:

| Database | Responsibility |
| --- | --- |
| `local_library.db` | Indexed media and library sources |
| `library_collections.db` | Playlists, favourites and collection membership |
| `app_state.db` | Playback/session state and recent items |
| `history.db` | Existing history and compatibility data |
| `podcasts.db` | Subscribed shows, feed episodes and progress |
| `imported_podcasts.db` | Local imported audio, artwork, captions and progress |
| `radio.db` | Radio station data |

Preferences and encrypted credentials remain in their existing stores. Do not
rename database files, reset preferences, or clear application data as part of
an architectural refactor.

## Dependencies and native builds

Desktop-only direct packages (`dbus`, `desktop_drop`, `ffi`, `media_kit`,
`path_provider_windows`, `smtc_windows`) have been removed. SQLite FFI is kept
only in development dependencies for host tests.

Keep `pubspec.lock` committed. `flutter pub get` resolves the current constraints;
use a targeted upgrade only when required. Path overrides contain native fixes
and should not be replaced casually with upstream packages. Packages without
Dart imports can still provide fonts, native registration or build tooling.
Gradle retains Media3, Chaquopy, JNA, codec and audio dependencies. Rust build
outputs and UniFFI bindings are regenerated by the Gradle `buildRustBackend`
task before `preBuild`; preserve the source crates, CMake inputs and lockfiles.

For Discord-enabled releases, stage the official SDK and license notices using
`scripts/setup_discord_sdk.sh`, then use `scripts/build_android.sh --production`.
The explicit `--lite` build is available when the optional SDK is unavailable.
See the plugin's own README for SDK provenance and licensing.

```sh
flutter clean
flutter pub get
dart scripts/gen_l10n.dart
dart format lib
flutter analyze
flutter test
flutter build apk --profile
flutter build apk --release
# Gradle uses the existing Flutter configuration and native preBuild tasks:
cd android
./gradlew :app:testDebugUnitTest :app:assembleRelease
```

Run device integration tests separately using the instructions in
[integration_test/README.md](integration_test/README.md). Full builds support
ARM64 and ARMv7; select supported ABIs with `MUSES_RUST_ANDROID_ABIS` when using
the release helper. `scripts/check_backend_apk.py` audits native APK contents.

## Signing and installing

Create ignored `android/key.properties` with `storeFile`, `storePassword`,
`keyAlias` and `keyPassword`. Never commit those values or keystores. Without
that file the existing Gradle configuration falls back to debug signing.
Release distribution requires the intended release key.

APKs are written to `build/app/outputs/flutter-apk/`. To update a connected
compatible device while preserving data, use `adb install -r <apk>`. The signing
certificate must match the installed application; resolve a mismatch with the
correct signing key rather than uninstalling the application. Verify playback,
background notifications, Bluetooth, indexing, lyrics, feed downloads and
YouTube imports on hardware; a successful build does not verify these flows.

## Adding features

Keep new feature state in `features/<feature>/application/`, data access in
`data/`, and composed UI in `presentation/`. Existing shared modules can remain
in place until a change justifies moving them. Use shared widgets for dialogs,
loading indicators, cached artwork, glass panels and navigation transitions;
retain specialized rendering where its visual or lifecycle behavior differs.
Use the existing playback runtime, database owners and platform channel
contracts. Add migrations for persistent changes and tests at the boundary
being changed. Search tests, manifests, Gradle/CMake source sets, resource and
asset paths, generated registration and string-based routes before deleting.

Generate a review inventory without reading credentials or deleting anything:

```sh
python3 scripts/audit_source.py --baseline 8495d49 \
  --output docs/maintenance/inventory.json
python3 -m unittest discover -s scripts -p 'test_*.py'
```

See [the cleanup report](docs/maintenance/CLEANUP_REPORT.md) for actual validation
results and remaining work; the commands above describe the workflow, not a
claim that every check passed.

## License

Muses is LGPL-3.0-only, deri. Preserve `LICENSE`, `COPYING`,
`NOTICE`, and all third-party notices. Bundled engines retain their original
license terms; see `THIRD_PARTY_NOTICES_PODCASTY.md` and their source directories.
