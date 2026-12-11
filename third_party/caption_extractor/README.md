# YouTube Caption Extractor — Native Android (Kotlin)

A standalone Android Studio project that ports the main extraction flow and timestamped transcript model from **devhims/youtube-caption-extractor v1.10.2** into native Kotlin.

> **Experimental / unofficial:** The upstream v1.10.2 implementation uses undocumented YouTube InnerTube player requests and caption-track URLs. This Android port follows that approach. It is not an official YouTube API or an endorsed YouTube SDK. YouTube can change or block these endpoints at any time. Use only where you have the right to access and process the captions, and review applicable platform terms and local law before deployment.

## Features

- Native Kotlin implementation (no WebView and no JavaScript runtime).
- YouTube URL parsing for `watch`, `youtu.be`, `shorts`, `live`, and `embed` URLs.
- Video ID validation.
- Video title and description retrieval.
- Caption-track selection: requested-language manual captions first, then requested-language auto captions, language-code matches, partial matches, and finally the first available track.
- JSON3 timestamped caption parsing.
- HTML tag removal and HTML entity decoding using Android's `Html.fromHtml`.
- English, Tamil, Hindi, Spanish, and arbitrary ISO language-code input.
- Transcript display with timestamps.
- Copy transcript.
- Export SRT and WebVTT files using Android's Storage Access Framework.
- Combined client-attempt error reporting.
- Basic unit tests for URL parsing and SRT/VTT formatting.

## Project structure

```text
YouTubeCaptionExtractorAndroid/
├── app/
│   ├── src/main/java/com/podcasty/youtubeextractor/
│   │   ├── MainActivity.kt
│   │   └── core/
│   │       ├── Models.kt
│   │       ├── TranscriptFormatters.kt
│   │       ├── YouTubeCaptionExtractor.kt
│   │       └── YouTubeUrlParser.kt
│   ├── src/test/java/com/podcasty/youtubeextractor/core/
│   └── build.gradle.kts
├── build.gradle.kts
├── settings.gradle.kts
└── gradle.properties
```

## Open in Android Studio

1. Extract this ZIP.
2. Open Android Studio.
3. Choose **Open** and select the extracted `YouTubeCaptionExtractorAndroid` folder.
4. Allow Gradle sync and install the Android SDK platform requested by the project (API 35).
5. Run the `app` configuration on an Android device or emulator with internet access.

The project uses Android Gradle Plugin 8.7.3, Kotlin 2.0.21, Java 17, Compose BOM 2024.12.01, and OkHttp 4.12.0. If you use a local Gradle installation, Gradle 8.9 is required by this AGP version. You can generate a wrapper from the project root with:

```bash
gradle wrapper --gradle-version 8.9
```

## How to use

1. Paste a YouTube video URL or an 11-character video ID.
2. Select a language chip or type a language code such as `en`, `ta`, `en-GB`, or `hi`.
3. Tap **Extract captions**.
4. Review the title, description, selected language, and timestamped segments.
5. Copy the transcript or export it as `.srt` or `.vtt`.

A video may have no captions, may be unavailable to the selected client profile, or may return a transient error. An empty transcript is not proof that the video has no captions in every language.

## Integrating the extractor into an existing Android app

Copy the `core` package into your application's source tree and add these dependencies if they are not already present:

```kotlin
implementation("com.squareup.okhttp3:okhttp:4.12.0")
implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
```

Add this permission to the manifest:

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

Call it from a coroutine (the extractor performs network work on `Dispatchers.IO`):

```kotlin
val extractor = YouTubeCaptionExtractor()
val details = extractor.getVideoDetails(
    videoUrlOrId = pastedUrl,
    lang = "en"
)

// details.title
// details.description
// details.subtitles: List<Subtitle>
// each Subtitle has start, dur, and text
```

For Podcasty, pass `details.subtitles` into the existing lyrics/transcript model after mapping `start` and `dur` to the timing fields your app already uses. Do not replace your existing player or UI with this sample screen.

## Important limitations

- This is a caption/metadata extractor only. It does **not** extract YouTube audio or video streams and does not implement playback.
- It does not bypass sign-in, age, private-video, region, or embedding restrictions.
- It does not use a proxy or rotate network identities.
- The client profile versions and response structures can become stale.
- Some videos may return metadata but no captions; some may fail entirely.
- The extractor should not be treated as a guaranteed production service. Add monitoring and a user-visible fallback in your application.

## Upstream source and attribution

Based on the public API shape, client-attempt flow, caption-track selection order, JSON3 parsing, and output model in:

- https://github.com/devhims/youtube-caption-extractor/releases/tag/v1.10.2
- https://github.com/devhims/youtube-caption-extractor/blob/v1.10.2/src/index.ts

The upstream project is MIT licensed. Its copyright and license notice are included in `LICENSE-UPSTREAM-MIT.txt`. This Android Kotlin implementation is a separate port and is not the upstream author's official Android release.
