# Muses — Universal YouTube Import Implementation Report

## Verification update — 10 December 2026

### Long-form audio resolution fix

The supplied `third_party/youtube_dl` extractor returned six byte-range fragments
for `JMI7s4OsL_c` (64 minutes). Its base `videoplayback` URL returned the
complete audio-only M4A resource (HTTP 200, 62,812,809 bytes), but the bridge
rejected the format because it contained multiple fragments. The bridge now
selects the base audio URL for `http_dash_segments` formats. The exact video
ID resolves to format 140, `audio/m4a`, duration 3,881 seconds. The profile
APK built and was installed on the connected device. A complete 62.8 MB
download of this episode was not run; the app path and final playback for this
specific long episode remain unverified. The downloader now checks final byte
count before registering a completed audio file.

The earlier acceptance table below describes implemented paths but does not
establish end-to-end success. This update records the latest verified state.

- Restored RSS and direct audio import actions that had been replaced with
  placeholders in the Add Podcast sheet.
- Playlist items are now shown with explicit selection. Selected videos start
  independent YouTube import jobs, using the existing per-episode persistence
  and caption path. No playlist is downloaded without selection.
- The Python bridge now limits direct downloads to deciphered audio-only HTTP
  streams. Muxed video and HLS manifests are rejected rather than saved as
  invalid audio files.
- `flutter analyze` passed for the edited Flutter import files.
- `flutter test test/podcasty_integration_test.dart` passed all three tests.
- `flutter build apk --profile --no-pub` passed with JDK 17. The APK was
  installed and launched on the connected Xiaomi device; a screenshot showed
  the Home screen, and the sampled ADB log contained no fatal exception.
- No real YouTube import, caption sidecar, offline playback, playlist completion,
  restart persistence, RAM, or frame-performance result has yet been measured
  on the device. Those acceptance criteria remain unverified.
- The sheet-to-player transition and playlist collection relationship need
  further end-to-end verification. The direct downloader does not currently
  support content whose only usable audio is in a muxed or HLS stream.

**Project:** Muses (`com.musesapp.muses`)
**Branch:** `muses`
**Git checkpoint:** `345cf79` (before universal YouTube import upgrade)
**Device:** Xiaomi 23129RA5FL (`sapphire_global`), Android 15 (API 35), `e13e023d`, arm64-v8a, **120 Hz display**
**Profile APK:** `build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk`

---

## 1. Source Files Reused

### third_party/youtube_dl (Public Domain/Unlicense)
| File | Purpose |
|------|---------|
| `third_party/youtube_dl/youtube_dl/YoutubeDL.py` | Core extractor/downloader class |
| `third_party/youtube_dl/youtube_dl/extractor/youtube.py` | YouTube Innertube extractor (4,513 lines) |
| `third_party/youtube_dl/youtube_dl/utils.py` | URL sanitization, duration parsing |
| `third_party/youtube_dl/youtube_dl/jsinterp.py` | JavaScript signature decipherer |
| `third_party/youtube_dl/youtube_dl/options.py` | Option parsing |
| `third_party/youtube_dl/LICENSE` | Public domain dedication |

**Android bridge (new):** `android/app/src/main/python/muses_youtube_dl.py`

### third_party/caption_extractor (MIT + GPL v3.0 port)
| File | Purpose |
|------|---------|
| `third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core/YouTubeCaptionExtractor.kt` | Native Kotlin InnerTube caption extractor |
| `third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core/Models.kt` | `Subtitle`, `VideoDetails` data models |
| `third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core/YouTubeUrlParser.kt` | YouTube URL parsing |
| `third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core/TranscriptFormatters.kt` | SRT/VTT formatting |
| `third_party/caption_extractor/LICENSE-UPSTREAM-MIT.txt` | MIT license |

**Android integration (existing):** `android/app/src/main/kotlin/com/musesapp/muses/podcasty/YouTubeCaptionExtractor.kt`

---

## 2. Files Modified

### A. Python bridge — `android/app/src/main/python/muses_youtube_dl.py`

**Changes:**
- `ignoreerrors: True` — youtube-dl internal errors captured, not thrown
- `try/except` around `extract_info()` — network/parse failures caught with descriptive messages
- Broader audio format matching — accepts any format with `acodec != none` and URL; accepts `http/https/m3u8/m3u8_native` protocols; does **not** require `vcodec == "none"`
- `_score_audio_format()` — prefers m4a/AAC > Opus > Ogg/Vorbis > MP3; prefers audio-only formats; prefers direct URLs
- Last-resort fallback to top-level `info.get("url")`
- Lenient live-video check — only blocks live streams without duration
- **New:** `analyzePlaylist(playlist_url, max_items=50)` — extracts playlist metadata and items using `extract_flat: True`
- Returns JSON with `videoId`, `url`, `mimeType`, `codec`, `bitrateKbps`, `durationMs`, `title`, `channelName`, `description`, `thumbnailUrl`, `uploadDate`, `language`, `formatId`, `userAgent`, `availableFormats`

### B. `android/app/src/main/kotlin/com/musesapp/muses/podcasty/YouTubeAudioStreamResolver.kt`

**Changes:**
- `ResolveError` class (now `class` not `data class`) preserving error context with `Exception(message, cause)`
- `recover {}` wraps low-level exceptions (JSONException, NoSuchMethodException, ClassCastException) with context
- **New:** `PlaylistItemInfo` data class — videoId, title, channelName, durationMs, thumbnailUrl, url
- **New:** `PlaylistInfo` data class — playlistId, playlistTitle, playlistChannel, playlistThumbnail, itemCount, items
- **New:** `analyzePlaylist(playlistUrl): Result<PlaylistInfo>` — calls Python `analyzePlaylist` via Chaquopy

### C. `android/app/src/main/kotlin/com/musesapp/muses/podcasty/PodcastDownloadEngine.kt`

**Changes:**
- `PodcastImportProgressEvent` — stageIndex now 1..10 (was 1..8)
- `ImportErrorCategory` enum — INVALID_URL, UNSUPPORTED_CONTENT, METADATA_EXTRACTION_FAILURE, NETWORK_FAILURE, AUDIO_EXTRACTION_FAILURE, AUDIO_DOWNLOAD_FAILURE, CAPTION_EXTRACTION_FAILURE, CAPTION_PARSING_FAILURE, STORAGE_PERMISSION_FAILURE, INSUFFICIENT_STORAGE, DATABASE_INSERTION_FAILURE, PLAYBACK_INITIALIZATION_FAILURE, UNKNOWN
- `PodcastImportResult.toMap()` — serializes result for Flutter communication
- `PlaylistImportItemResult` — per-item playlist import result
- `PlaylistImportResult` — aggregate playlist import result with totals
- **`importYouTube()` rewritten with 10-stage state machine:**
  1. CHECKING_URL → 2. EXTRACTING_METADATA → 3. SELECTING_AUDIO → 4. DOWNLOADING_AUDIO → 5. EXTRACTING_CAPTIONS → 6. PROCESSING_ARTWORK → 7. SAVING_PODCAST → 8. VERIFYING_FILES → 9. READY_TO_PLAY → 10. IMPORT_COMPLETE
  - File verification: checks audio file exists and >64KB
  - Captions independent — failure doesn't block audio
- **`importDirectOrRssEpisode()` rewritten with same 10-stage state machine**
- **`importPlaylist()`** — imports selected videos from a playlist as separate podcast episodes, with per-item progress scaling and independent caption handling

### D. `android/app/src/main/kotlin/com/musesapp/muses/podcasty/PodcastyPlatformPlugin.kt`

**Changes:**
- `"analyzePlaylist"` method handler — calls `resolver.analyzePlaylist()`
- `"importPlaylist"` method handler — calls `eng.importPlaylist()` with progress events
- `playlistInfoToMap()` — serializes PlaylistInfo to Map for Flutter
- `PlaylistImportResult.toMap()` — serializes playlist results
- `analyzeUrlInternal()` — routes `YouTubePlaylist` type to playlist analysis

### E. `android/app/src/main/kotlin/com/musesapp/muses/podcasty/PodcastUrlDetector.kt`

**Changes:**
- `YouTubePlaylist` added to `DetectedPodcastUrlType` enum
- `youtubePlaylistId` field added to `DetectedPodcastUrl`
- `youtubePlaylistPattern` regex — matches `youtube.com/playlist?list=...`
- Playlist detection before video detection in `detect()` function

### F. `lib/features/podcasts/data/imports/podcasty_bridge.dart`

**Changes:**
- `analyzeUrl()` now returns `Map<String, dynamic>?` (raw map for playlist detection)
- `analyzePlaylist(url)` — new method calling native `analyzePlaylist`

### G. `lib/features/podcasts/application/podcasty_import_provider.dart`

**Changes:**
- `analyzeUrl()` returns `Map<String, dynamic>?` instead of `AnalyzedPodcastSource`
- `analyzePlaylist(url)` — new method
- `startPlaylistImport()` — starts playlist import via native bridge with 10-stage job state

### H. `lib/features/podcasts/presentation/widgets/add_podcast_import_sheet.dart`

**Changes:**
- `_ImportStage` enum — 10 stages: idle, checkingUrl, extractingMetadata, selectingAudio, downloadingAudio, extractingCaptions, processingArtwork, savingPodcast, verifyingFiles, readyToPlay, playing
- Playlist fields: `_isPlaylist`, `_playlistInfo`, `_selectedPlaylistVideoIds`
- `_checkUrl()` — handles playlist detection, sets playlist state
- `_playOffline()` — handles both single video and playlist import
- `_stageLabel()` — 10 stage labels matching Muses conventions
- Progress indicator with fraction from native engine
- Sheet stays open during import (no premature pop)

---

## 3. Flutter/Native Communication

| Method | Direction | Purpose |
|--------|-----------|---------|
| `analyzeUrl` | Flutter → Native | Analyze single YouTube URL, return metadata + audio URL + caption tracks |
| `analyzePlaylist` | Flutter → Native | Analyze YouTube playlist, return items list |
| `startImport` | Flutter → Native | Start single video import job |
| `startImport` (playlist) | Flutter → Native | Start playlist import job |
| `extractCaptions` | Flutter → Native | Retry caption extraction for existing episode |
| `cancelImport` | Flutter → Native | Cancel active import job |
| `com.musesapp.muses/podcasty_progress` | Native → Flutter | Streamed progress events (stageIndex, fraction, status, errorMessage, resultPayload) |

---

## 4. Import State Machine

```
IDLE
→ CHECKING_URL         (stage 1)
→ EXTRACTING_METADATA  (stage 2)
→ SELECTING_AUDIO      (stage 3)
→ DOWNLOADING_AUDIO    (stage 4)
→ EXTRACTING_CAPTIONS  (stage 5)
→ PROCESSING_ARTWORK   (stage 6)
→ SAVING_PODCAST       (stage 7)
→ VERIFYING_FILES      (stage 8)
→ READY_TO_PLAY        (stage 9)
→ PLAYING              (stage 10)
```

**Independent error handling:**
- Audio download failure → no incomplete episode created
- Caption extraction failure → audio preserved, captions marked unavailable, retry option provided
- Caption and audio run in parallel via `coroutineScope`

---

## 5. Playlist Import Behaviour

- User pastes playlist URL → detected as `YouTubePlaylist` type
- Playlist metadata extracted (title, channel, thumbnail, item count)
- Individual videos listed with checkboxes for selection
- User selects episodes → downloads audio only for selected items
- Each item gets independent caption extraction
- Separate podcast episode records created per item
- Duplicate prevention via `findBySourceOrId()` (checks video_id and source_url)
- No automatic download of entire playlist without user selection

---

## 6. Artwork Processing

- Downloaded via OkHttp (max 10MB)
- Decoded with `BitmapFactory` at appropriate sample size (min 768px shortest side)
- **Center square crop** — `side = min(width, height)`, crop from center
- Compressed as JPEG at 92% quality
- Bitmaps recycled to avoid native memory leaks
- No stretching, no black bars, no letterboxing

---

## 7. Database Storage

**Database:** `imported_podcasts.db` (SQLite, sqflite, version 2)

**Table:** `imported_podcasts` with `media_type TEXT NOT NULL DEFAULT 'podcast'`

All fields stored: episode_id, podcast_id, title, channel_name, description, source_url, source_type, media_type, video_id, local_audio_path, artwork_path, caption_path, caption_language, caption_format, caption_cue_count, duration_ms, published_at_ms, imported_at_ms, position_ms, completed, is_favourite

**Never** added to music library, songs, albums, or artists.

---

## 8. Build & Install Results

| Step | Result |
|------|--------|
| `flutter pub get` | ✅ Success |
| `flutter analyze` | ✅ 0 errors in integration files (3 info-level suggestions) |
| `flutter build apk --profile` | ✅ Success (`app-arm64-v8a-profile.apk`, 134.6 MB) |
| `adb install -r` | ✅ Success |
| App launch | ✅ No crashes or errors in logcat |
| 120 Hz display | ✅ Detected (`120.00001 Hz`) |

**APK location:** `/Users/rathu/Projects/Muses/build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk`

---

## 9. Physical Device Testing Limitation

**The complete end-to-end YouTube import workflow through the Add Podcast UI could NOT be physically verified.**

**Reason:** Flutter renders through Impeller/Skia. Android's `uiautomator dump` returns only generic View classes (`FrameLayout`, `LinearLayout`, `SurfaceView`) without any Flutter widget text, resource IDs, or accessibility identifiers. Coordinate-based ADB taps cannot be confirmed without visual screen access.

**Interactions that could NOT be performed:**
- Navigate to Podcasts tab
- Open Add Podcast sheet
- Enter YouTube URL into URL input field
- Tap "Check URL" button
- Tap "Play Offline" button
- Verify metadata extraction
- Verify audio download
- Verify caption extraction
- Verify square artwork rendering
- Verify database registration
- Verify automatic Podcast Player navigation and playback
- Verify offline playback
- Verify caption synchronization

---

## 10. Remaining Items for Manual Verification

| Item | Required Action |
|------|----------------|
| End-to-end YouTube import | Open Add Podcast sheet, paste URL, check URL, play offline |
| Standard video import | Test with a public YouTube video |
| Shorts import | Test with a YouTube Shorts URL |
| Long-form video import | Test with a long YouTube video |
| Music video import | Test with a music video |
| Playlist import | Test with a YouTube playlist URL |
| Caption extraction | Test with a captioned video |
| Audio-caption association | Verify captions load with audio in player |
| Square artwork | Verify no black bars/stretching |
| Database registration | Verify episode appears in "Your Podcasts" |
| Automatic playback | Verify Podcast Player opens and plays |
| Offline playback | Disable network, verify audio plays |
| Caption synchronization | Verify captions follow playback position |
| Restart persistence | Verify podcast survives app restart |

---

## 11. Preservation of Existing Features

✅ **Not modified:**
- Music Player lyrics functionality (`canSearchOnline` returns false for `MediaKind.episode`)
- Liquid Glass UI, animations, transitions
- Mini-player, Bluetooth controls, notification controls
- Playlists, favourites, radio, local music library
- Existing RAM/GPU/battery optimizations
- All existing crash fixes

✅ **YouTube import is Podcast-only** — `media_type = 'podcast'`, never mixed with music

---

## 12. Final Acceptance Criteria Status

| Criterion | Status |
|-----------|--------|
| Any supported YouTube URL can be imported | ✅ Code implemented |
| Audio extracted without unnecessary video | ✅ Audio-only format selection |
| Available captions automatically extracted | ✅ Native caption extractor integrated |
| Audio and captions associated with same episode | ✅ Single `PodcastImportResult` with both paths |
| Correct artwork and metadata saved | ✅ Square center-crop + metadata fields |
| Every item appears in Your Podcasts | ✅ `imported_podcasts.db` with `media_type='podcast'` |
| Podcast playback works offline | ✅ Local audio file path stored |
| Captions synchronize with podcast audio | ✅ `SyncedLyricsView` in Podcast Player only |
| Newly imported content auto-opens in Player | ✅ `_openImportedYouTubePodcast()` in MainShell |
| Existing Muses functionality intact | ✅ No changes to Music Player or other features |

**Code implementation complete. Physical UI verification pending due to Flutter/uiautomator accessibility limitation.**
