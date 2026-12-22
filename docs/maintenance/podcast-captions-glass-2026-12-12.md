# Podcast caption and Liquid Glass investigation — 12 December 2026

## Scope and checkpoint

Checkpoint tag: `checkpoint/podcast-glass-20261212`, object `46919a1578974b4e3b06c992087c4ce6b447cf94`. This preserves the tracked work already present at the start; it does not reset the worktree. The initial diff was also saved in `.tmp/podcast-glass-baseline/preexisting.patch`.

The user explicitly authorized narrowly gated podcast hooks in the shared player screen, lyric renderer and native bridge. Music playback methods, the Music timing path, settings, artwork, lock-screen lyrics and glass visual parameters were not intentionally changed. Shared source files therefore are **not byte-for-byte unchanged**; optional hooks default to the existing Music path.

## Caption findings and changes

- Language-only selection could not distinguish two tracks with the same language. The exact selected `vssId` now passes through import and refresh UI, provider, platform bridge and extractor.
- Extraction errors previously invoked a second extractor without proof of exact track identity. That fallback was removed. Missing, ambiguous, manual and translated substitutes fail explicitly, leaving audio playback available.
- The extractor validates returned video metadata and caption URL video/language against the request. Track language stays independent of audio selection.
- Normalized JSON stores video ID, track ID, language, ASR classification, translation state, JSON3 format, extractor version, original-source SHA-256 and a composite cache identity. Track-specific source/JSON copies retain that identity. Canonical sidecars are checked against original-source hashes on reads.
- Refresh verifies the video against the downloaded audio filename and existing identity. Stale concurrent refreshes cannot publish over a newer request. Dart state also rejects superseded responses and retains current episode progress rather than copying an outdated episode object.
- JSON3 word offsets remain source timestamps. There is no equal-interval word generation. The prior timestamp index preserves gaps, duplicate validation and overlapping cue lookup.
- RSS JSON previously fabricated zero starts and 2.5-second ends; VTT/JSON normalization also truncated overlaps and forced 100ms durations. Invalid starts/ends are now rejected, missing ends remain unknown, overlaps remain intact, and original downloaded transcript data is retained.

## Playback clock and rendering

`getPodcastClock` reads `ExoPlayer.currentPosition` on Media3's existing playback looper. It matches the requested source against the actual current native item before returning position in integer microseconds, playing state, buffering state and speed. The existing Music `getPosition` remains unchanged.

Downloaded podcast caption documents parse once in an isolate. A generation-guarded podcast engine holds an indexed timeline. The foreground view requests raw snapshots every other display frame with at most one outstanding request; transport changes request fresh snapshots too. Hidden/background caption surfaces stop frame work and resynchronize on return. Timestamps are never speed-scaled.

The existing Muses lyric layout, typography, scrolling and word rendering are reused. Optional podcast inputs bypass Music's display lead, backward smoothing, boundary timers, global lyric offset and stopwatch interpolation. Only relevant line/word subtrees update. Source metadata refreshes reload the matching episode. Old YouTube sidecars without identity must be refreshed before the new validated view will display them.

The podcast lock-screen adapter still requires separate verification; passing foreground tests does not prove background notification timing.

## Glass findings and changes

The glass renderer already contains shader reuse, geometry caching, retained layers, grouped backdrop handling and cached frost/blur passes. No shader, sigma, glass quality, tint, refraction, reflection, corner, spring or duration was reduced or replaced.

The live shadow painting path constructed identical immutable blur filters repeatedly. It now uses a bounded 16-entry LRU cache keyed by exact sigma, preserving `TileMode.decal`. Animated unique values cannot grow this cache indefinitely. This removes allocation work; **a substantial GPU/FPS improvement has not been established**. Muses surfaces with no shadows cannot benefit from this particular cache.

Opt-in `MUSES_FRAME_DIAGNOSTICS=true` profile instrumentation collects engine `FrameTiming` phases and RSS without adding render objects. Podcast boundary logs distinguish Media3 clock-detection lateness from source transcription accuracy and actual screen presentation. Diagnostics are disabled in the ordinary release build.

## Physical-device baseline

Redmi 23129RA5FL, serial `e13e023d`, Android 15/API 35, ARM64. Both `adb devices -l` and `flutter devices` detected the physical phone. No uninstall, app-data clearing or downgrade flag was used.

The pre-change process snapshot reported 274,611 kB total PSS and 162,680 kB RSS, with substantial swap. These are one process snapshot, not a long-session memory comparison. Historical Android `gfxinfo` showed 371 frames and 46.36% janky frames, with invalid/sentinel GPU histogram buckets. A fresh scroll produced **zero** `gfxinfo` frames; those counters are unsuitable as Flutter FPS measurements. A ~21MB baseline system trace is retained, but does not contain Flutter UI/raster phase samples. CPU output covers an older system sampling window and is not a reliable task-specific before/after measurement.

Baseline screenshots: `.tmp/podcast-glass-baseline/app-before.png` and `authorized-video-tracks.png`.

Authorized source supplied by the user: `https://youtu.be/R3a6Ds5fjbw`. The installed app's analysis UI returned English auto-generated captions; it did not expose a Tamil track. This is an observation about that extractor response, not proof that every YouTube client returns the same inventory. No Tamil verification or original-audio-language claim follows from it.

## Validation status

Initial podcast JVM run: 18 tests passed. Initial targeted Dart index/identity/cache run: 12 passed. Podcast authoritative renderer plus existing Music lyric-clock and auto-import tests: 15 passed. The renderer test verifies that five seconds of wall time cannot advance captions and an 11ms backward seek is honored.

The full analyzer initially identified a test override needing the new optional track-ID parameter; this was fixed. The shared-hook scoped analyzer subsequently passed. Further final checks and device measurements are pending.

The complete Flutter suite has reported numerous failures in unmodified library/settings/player UI areas. These have not all been compared against the checkpoint, so they are not being declared pre-existing or harmless. A full regression pass cannot currently be claimed.

## Limits on claims

No measured acoustic synchronization error, end-to-end displayed-caption error, Bluetooth latency, long-session drift, Tamil extraction success, frame-rate improvement or zero-dropped-frame result is claimed. Source ASR transcription errors remain YouTube content errors. No forced-alignment model or fabricated word timings were added.

Builds and final device results will be recorded after validation completes.
