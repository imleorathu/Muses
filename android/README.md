# Android host and native channel contract

Muses ships only an Android application host. The application ID and Kotlin
namespace remain `com.musesapp.muses`. Shared/vendor compatibility code does not
constitute another supported application platform.

## Source ownership

| Location | Responsibility |
| --- | --- |
| `app/src/main/kotlin/com/musesapp/muses/MainActivity.kt` | Flutter activity, channel dispatch, lifecycle and display integration |
| `MainActivity*.kt`, `Saf*.kt` alongside it | Library indexing, SAF grants, metadata, streams and file IO |
| `SharedEngineChannels.kt` | Playback-safe channels available to the shared engine |
| `Media3PlayerPlugin.kt`, `Media3Player.kt` and helpers | Android playback engine and events |
| `UsbBitPerfectPlugin.kt`, USB/Oboe helpers and C++ | Direct USB/native audio output |
| `podcasty/` | Podcast URL analysis, audio download, stream resolution and caption adapter |
| `app/src/main/python/muses_youtube_dl.py` | Narrow Chaquopy adapter to supplied youtube-dl source |
| `app/src/rust/kotlin/` | Core backend dispatch and native data jobs |
| `app/src/main/cpp/` | CMake integration and pinned codec/audio sources |
| `app/src/main/res/` | Manifest-referenced layouts, widget resources, icons and configuration |
| `app/src/test/`, `app/src/androidTest/` | JVM contracts and Android instrumentation |

Keep the existing Kotlin package while extracting helpers. JVM contract tests
read some source paths directly, and manifests and Flutter registration also
refer to class names. Moving a file requires updating those consumers.

## Shared engine and playback

`MainActivity` obtains the Flutter engine from `AudioServicePlugin` and does not
destroy it with the activity. This ownership avoids a second engine and double
FlutterJNI destruction while background playback continues. Do not replace it
with a separately constructed engine during a source cleanup.

`com.ryanheise.audioservice.AudioService` and its media button receiver remain
manifest-declared. They provide media browsing, background playback,
notifications and Bluetooth/media controls. `BackgroundWorkService` supports
longer data work and has its own foreground-service lifecycle; it is not a
second audio player. Preserve foreground service types, notification channels,
wake-lock policies and timeout handling.

## Channels

Names, method/argument keys and event payloads are compatibility contracts.
Update Dart, Kotlin and relevant tests together when changing them.

| Channel | Owner |
| --- | --- |
| `com.musesapp.muses/backend` | `PlatformBridge`, `MainActivity`, `SharedEngineChannels` and Rust dispatch |
| `com.musesapp.muses/covers` | Shared engine cover access |
| `com.musesapp.muses/library_scan_progress_stream` | Library progress stream registration |
| `com.musesapp.muses/download_progress_stream` | Existing compatibility progress registration |
| `com.musesapp.muses/media3_player` | `Media3PlayerPlugin` |
| `com.musesapp.muses/media3_player/events/<playerId>` | Per-player events |
| `com.musesapp.muses/usb_pcm` and `/usb_pcm/events` | USB audio methods and events |
| `com.musesapp.muses/audio_route` | USB/audio route integration |
| `com.musesapp.muses/podcasty` | Podcast import methods |
| `com.musesapp.muses/podcasty_progress` | Podcast import progress/results |

The backend method set and dispatcher live in `MainActivity.kt`; calls outside
the native set route through `SelectedCoreBackend.kt` on `Dispatchers.IO`.
`MainActivityRoutingTest` checks native routing consistency. Existing legacy
backend names are compatibility surfaces, not permission to restore removed
Extensions or general-download navigation.

Large replies may use a `{"__json_file":"<path>"}` envelope. The Dart bridge
reads/decodes and deletes the temporary file. Preserve native spill cleanup and
cancellation; replacing this with large synchronous platform messages can
increase memory use and block the UI.

## Storage and indexing

SAF folder selection persists URI grants. Keep saved grants and setup selection
acknowledgement across activity/process recreation. Native helpers implement
full/incremental scans, resumable checkpoints, batched document queries,
metadata access, temp copies and playback descriptor leases. Always release
leases and temporary files through their existing owners. Do not use direct
filesystem paths as a replacement for content URIs.

## Extraction engines

`app/build.gradle.kts` includes `../third_party/youtube_dl` as a Chaquopy source
root and `../third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core`
as Kotlin source. Only caption core is compiled into Muses; the upstream example
host remains reference source. The native `podcasty/YouTubeCaptionExtractor.kt`
is an adapter, not a duplicate copy of that engine. Preserve upstream licensing
and extractor registry files, including dynamically selected Python modules.

## Native generation and verification

`buildRustBackend` runs before `preBuild`. UniFFI Kotlin bindings and native
libraries under `rust_backend/target/` are generated inputs to the Android
build. Their source crates, lockfiles and generator scripts remain required.
JNA and its R8 keep rules are required for native binding initialization.

Use a complete JDK 25 with `jlink`; Gradle's daemon criteria can otherwise
select an editor-bundled installation that lacks it. SDK/NDK/CMake requirements,
signing instructions and Flutter commands are in [the project README](../README.md).

```sh
./gradlew :app:testDebugUnitTest
./gradlew :app:assembleRelease
```

Instrumentation and real playback/SAF/Bluetooth checks require a compatible
connected Android device. Install updates with matching signing credentials
and `adb install -r`; never uninstall or clear user data to bypass a mismatch.
