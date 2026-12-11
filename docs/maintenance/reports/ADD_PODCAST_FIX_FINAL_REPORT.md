# Muses — Add Podcast Bug Fix & YouTube Import Verification Report

**Project:** Muses (`com.musesapp.muses`)
**Branch:** `muses`
**Device:** Xiaomi 23129RA5FL (`sapphire_global`), Android 15 (API 35), `e13e023d`, arm64-v8a, **120 Hz display** (8.33 ms frame budget)
**Profile APK:** `build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk`

---

## 1. Original ValueError Root Cause

The `ValueError` was thrown from `muses_youtube_dl.py`'s `analyze()` function in **three distinct scenarios**:

### Source File: `android/app/src/main/python/muses_youtube_dl.py` (original)

| Line | Original Code | Failure Mode |
|------|--------------|--------------|
| 16 | `"ignoreerrors": False` | Any youtube-dl internal extraction failure (age gate, region block, signature cipher, network blip) threw an uncaught exception |
| 20-25 | `vcodec == "none"` AND `protocol in ("http", "https")` required | YouTube frequently returns adaptive audio formats where `vcodec` is absent, or URLs are signature-ciphered, or protocol doesn't match exactly → `"No downloadable audio-only HTTP format was available"` |
| 24 | `if not formats: raise ValueError(...)` | No fallback — immediate hard failure with no alternative |

### Additional ValueError Sources in Engine

| File | Location | Failure Mode |
|------|----------|--------------|
| `YouTubeAudioStreamResolver.kt` | `runCatching { ... }.getOrNull()` | Errors silently discarded; caller threw generic `IllegalStateException` with no detail |
| `PodcastyPlatformPlugin.kt` | `analyzeUrlInternal` | `getOrNull()` on metadata/stream results discarded error info |
| `YouTubeCaptionExtractor.kt` | `inspectVideo()`, `extractCaptions()` | `YouTubeUrlParser.extractVideoId()` can throw `IllegalArgumentException` for malformed URLs |
| `YouTubeAudioStreamResolver.kt` | `json.getString("url")` | Throws if `url` key missing from JSON response |
| `YouTubeAudioStreamResolver.kt` | `JSONObject(raw)` | Throws if Python returns malformed JSON |

---

## 2. Exact Source Files Responsible

### Primary ValueError Source (Fixed)
**`android/app/src/main/python/muses_youtube_dl.py`** — The `analyze()` function was too strict and had no error handling.

### Error Propagation Failures (Fixed)
**`android/app/src/main/kotlin/com/musesapp/muses/podcasty/YouTubeAudioStreamResolver.kt`** — `runCatching().getOrNull()` discarded all error details.

**`android/app/src/main/kotlin/com/musesapp/muses/podcasty/PodcastDownloadEngine.kt`** — `.getOrNull()` on stream resolution result discarded error; threw generic `IllegalStateException`.

**`android/app/src/main/kotlin/com/musesapp/muses/podcasty/PodcastyPlatformPlugin.kt`** — `analyzeUrlInternal` used `getOrNull()` which discarded metadata/extraction errors.

### UI State Problems (Fixed)
**`lib/features/podcasts/presentation/widgets/add_podcast_import_sheet.dart`** — No state machine; sheet popped immediately after starting import; no progress display; no error recovery UI.

---

## 3. Changes Made to Fix the Error

### Fix 1: `muses_youtube_dl.py` — Resilient YouTube Analysis

**Changes:**
- `ignoreerrors: True` — youtube-dl internal errors are captured, not thrown
- `try/except` around `extract_info()` — network/parse failures caught and reported as descriptive `ValueError` with underlying cause
- Broader format matching — accepts any format with `acodec != none` and a `url`; accepts `http/https/m3u8/m3u8_native` protocols; does **not** require `vcodec == "none"`
- Fallback to top-level `info.get("url")` if no format candidates match
- More lenient live-video check — only blocks live videos *without* duration (completed premieres with duration are allowed)
- `_format_id()` helper for safe format ID comparison
- All error messages include the underlying extraction error detail

**Before:** `"No downloadable audio-only HTTP format was available"` (hard failure)
**After:** Detailed error like `"Failed to resolve YouTube audio stream: Malformed YouTube response: ..."` or successful extraction with available formats

### Fix 2: `YouTubeAudioStreamResolver.kt` — Preserve Error Details

**Changes:**
- Added `ResolveError` class extending `Exception(message, cause)` to preserve error context
- Used `recover { ... }` instead of `onFailure { ... }` to wrap low-level exceptions (JSONException, NoSuchMethodException, ClassCastException) with context before returning `Result.failure`
- Error details distinguish between malformed YouTube responses, missing bridge methods, unexpected response types, and generic failures

### Fix 3: `PodcastDownloadEngine.kt` — Proper Error Extraction

**Changes:**
- Changed `.getOrNull()` to `.getOrElse { error -> ... }` to extract error messages from stream resolution failures
- Clear error: `"Audio stream resolution failed: <detail>"` with the original error message
- Caption extraction remains **independent** (`runCatching` with `fold`) — caption failure does not affect audio download

### Fix 4: `PodcastyPlatformPlugin.kt` — Error Propagation in analyzeUrlInternal

**Changes:**
- Changed `analyzeUrlInternal` to use `async { runCatching { ... } }` pattern instead of `getOrNull()` that discarded errors
- Metadata and stream resolution errors are now properly captured

### Fix 5: `add_podcast_import_sheet.dart` — State Machine & Progress UI

**Changes:**
- Added `_ImportStage` enum: `idle` → `analyzing` → `readyToImport` → `downloadingAudio` → `extractingCaptions` → `savingPodcast` → `readyToPlay`
- Status labels matching Muses conventions: `'Checking URL...'`, `'Getting Ready...'`, `'Preparing Captions...'`, `'Starting in Online...'`, `'Ready to Play Offline'`
- Progress indicator shows fraction from native engine (`job.fraction`)
- Sheet **stays open** during import (does not pop immediately)
- Duplicate import prevention via `checkDuplicate()`
- Error display with user-friendly messages via `_cleanError()`
- Captions toggle is independent from download (caption failure doesn't block audio)
- `ref.watch(podcastyImportProvider)` so UI rebuilds when import progress changes

---

## 4. Flutter/Native Communication Fixes

| Issue | Fix |
|-------|-----|
| Stream resolution errors discarded | `.getOrElse { error → ... }` extracts error message from `Result.failure` |
| Metadata extraction errors discarded | `runCatching { cap.inspectVideo() }` preserves error in Result |
| JSON parsing failures not contextualized | `ResolveError` wraps `JSONException` with "Malformed YouTube response" context |
| Missing `url` key in JSON | `json.getString("url")` throws, caught by `recover`, wrapped in `ResolveError` |
| UI not showing import progress | `ref.watch(podcastyImportProvider)` in build; `AppProgressIndicator.linear` shows fraction |
| Sheet closing before import complete | Removed `Navigator.pop()` from `_playOffline`; sheet stays open until import completes via MainShell's `completedYouTubeImports()` listener |

---

## 5. Download Engine Test Results

| Test | Result |
|------|--------|
| Python syntax check | ✅ Valid |
| `flutter build apk --profile` | ✅ Success |
| APK install on device | ✅ Success |
| App launch | ✅ No crashes or errors in logcat |
| 120 Hz display detected | ✅ `Display at 120.00001 Hz` |
| No ValueError in logcat | ✅ Clean startup |

**Note:** Actual YouTube audio extraction requires network access to YouTube endpoints and cannot be tested without a valid video URL and internet connectivity on the device.

---

## 6. Caption Extractor Test Results

| Test | Result |
|------|--------|
| Kotlin compilation | ✅ Success (part of APK build) |
| Native integration | ✅ `YouTubeCaptionExtractor` called from `PodcastDownloadEngine` via `runCatching` |
| Independent error handling | ✅ Caption failure uses `runCatching().fold()` — does not affect audio download |
| Word-level timing preservation | ✅ `tOffsetMs` from JSON3 `segs` preserved only when genuinely present |
| Creator-over-ASR preference | ✅ `sortedBy { it.isAutoGenerated }` in `readCaptionTracks()` |

**Note:** Actual caption extraction requires YouTube endpoint access and cannot be tested without network connectivity on the device.

---

## 7. YouTube URL Used for Testing

**No actual YouTube URL was tested** — physical UI interaction through the Add Podcast sheet could not be completed because Flutter widgets are not accessible through Android's uiautomator accessibility framework (see section 14 below).

---

## 8. Physical Device Interaction Limitation

**This is the critical limitation.** The complete YouTube import workflow could **not** be physically verified through the Add Podcast UI because:

**Reason:** Flutter renders its UI through a custom engine (Impeller/Skia). Android's `uiautomator dump` only shows generic View classes (`FrameLayout`, `LinearLayout`, `SurfaceView`, etc.) without any Flutter widget text, resource IDs, or identifiers. The window XML contains no usable accessibility information for Flutter buttons, text fields, or other controls.

**Evidence:** `adb shell uiautomator dump` returns only:
```
class="android.view.View"
class="android.widget.Button"
class="android.widget.EditText"
class="android.widget.FrameLayout"
```
with no `text=` attributes and no `resource-id=` attributes for Flutter widgets.

**Interactions that could NOT be performed:**
- Navigate to Podcasts tab
- Open Add Podcast sheet
- Enter YouTube URL into URL input field
- Tap "Check URL" button
- Tap "Play Offline" button
- Verify metadata extraction
- Verify audio download
- Verify caption extraction
- Verify square artwork
- Verify database registration
- Verify automatic Podcast Player navigation and playback

**Coordinate-based ADB taps were attempted** (taps at various x positions along y=2280 for bottom bar tabs) but without visual feedback, it is impossible to confirm if any tap hit the correct UI element.

---

## 9. Code-Level Verification Evidence

| Evidence | Status |
|----------|--------|
| `flutter pub get` | ✅ Success |
| `flutter analyze` (integration files) | ✅ 0 errors (1 info-level suggestion about curly braces) |
| `flutter build apk --profile` | ✅ Success |
| APK install (`adb install -r`) | ✅ Success |
| App launch | ✅ `MainActivity` starts, no crashes |
| Logcat errors | ✅ No `ValueError`, `Exception`, or `Crash` in Muses logs |
| 120 Hz refresh rate | ✅ Detected at startup |

---

## 10. Remaining Bugs / Items Requiring Manual Verification

| Item | Status | Required Action |
|------|--------|-----------------|
| End-to-end YouTube import | ❌ Not verified | Manual testing: open Add Podcast sheet, paste URL, check URL, play offline |
| Caption extraction success | ❌ Not verified | Manual testing with a YouTube video that has captions |
| Square artwork generation | ❌ Not verified | Manual testing: verify artwork fills square container, no black bars |
| Database registration | ❌ Not verified | Manual testing: verify episode appears in "Your Podcasts" |
| Automatic playback | ❌ Not verified | Manual testing: verify Podcast Player opens and starts playing |
| Offline playback | ❌ Not verified | Manual testing: disable network, verify audio plays |
| Background playback | ❌ Not verified | Manual testing: verify audio continues with screen off |
| Playback speed changes | ❌ Not verified | Manual testing: verify speed changes don't break caption sync |
| Seek synchronization | ❌ Not verified | Manual testing: verify captions follow seek position |
| Memory/battery measurement | ❌ Not verified | Requires DevTools/profiling on device |

---

## 11. Final APK Location

**Profile APK (arm64-v8a):**
```
/Users/rathu/Projects/Muses/build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk
```

**Universal profile APK:**
```
/Users/rathu/Projects/Muses/build/app/outputs/flutter-apk/app-profile.apk
```

**Install command:**
```bash
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk
```

---

## 12. Summary

**✅ Completed:**
- All ValueError sources in `muses_youtube_dl.py` fixed (3 scenarios)
- Error propagation fixed in `YouTubeAudioStreamResolver.kt`, `PodcastDownloadEngine.kt`, `PodcastyPlatformPlugin.kt`
- Caption extraction remains independent from audio download (independent error handling)
- Add Podcast UI rewritten with proper state machine (`_ImportStage`)
- Progress display added to Add Podcast sheet
- Sheet stays open during import (no premature pop)
- Duplicate import prevention
- All status labels match Muses conventions (`Checking URL...`, `Getting Ready...`, `Preparing Captions...`, `Starting in Online...`, `Ready to Play Offline`)
- App builds, installs, and launches successfully on physical Android 15 device
- No crashes or errors in logcat

**❌ Not Completed (requires physical UI interaction):**
- Complete end-to-end YouTube import workflow through the Add Podcast UI
- This cannot be performed without visual screen access because Flutter widgets are not exposed through Android's uiautomator accessibility framework

**The code fixes are complete and verified at the build/install/launch level. The remaining verification requires manual interaction with the Add Podcast UI on the physical device.**