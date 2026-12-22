# Downloaded podcast caption synchronization after seeking

## Confirmed defects

The caption section assumed Media3 was always the active backend. This device
uses the standard engine, because the Media3 beta setting is off. A Media3-only
clock query therefore returned no sample even while the podcast was playing.
Caption reads now use the selected engine through a source-checked handler API.
Media3 retains its direct native snapshot; a null snapshot falls back to the
selected deck, including restored paused sessions. No engine preference is
changed. The handler rejects results if the source or playback generation
changes during a read, and does not extrapolate paused restoration positions.

The downloaded podcast path in Now Playing depended on
`displayMetadata.importedPodcast`. Playback-session deserialization filters
display metadata through a bounded tag whitelist, which removes that flag.
After restoring a session, the same episode therefore used the music lyric
renderer instead of the podcast renderer. On the connected Redmi, the restored
episode displayed music-style overlapping lines and emitted no podcast-clock
diagnostics. Freshly opening the imported card took the podcast path.

Now Playing resolves imported episodes through `currentImportedPodcastProvider`.
It checks the current media kind and matches the source to an episode owned by
the imported-podcast library. It also reacts when that library finishes loading.
This repairs existing sessions without changing the session format or metadata
whitelist. Songs and unrelated feed episodes retain their existing renderer.

The podcast reader also discarded refresh requests while a native read was in
flight. A delayed pre-seek response could overwrite the display after a newer
seek. While paused, no display ticker guaranteed another read.

`PodcastCaptionSyncEngine.refreshClock` serializes reads and coalesces pending
refreshes. Transport/seek-preview changes invalidate pre-seek responses and
request a new native sample. Each accepted sample publishes its selection
before its clock notification, so caption rows and word highlighting observe
the same position. Ordinary ticks do not accumulate waiters while native reads
are slow. Reloaded episodes use the newest reader and generation.

Original source timestamps, episode adjustment, playback speed, audio files,
lyric layout, optical effects and animation curves/durations are unchanged.
The preview listener is also transferred correctly if its owner is replaced.

Device inspection also exposed separator-free JSON3 word tokens. The shared
renderer concatenates these strings, so words ran together even though the
cue text retained spaces. Parsing now restores separators from the exact cue
text when every token matches, retaining every original word timestamp. It
does not split tokens or insert estimated timing.

## Test coverage

New clock regressions cover delayed forward/backward seeks while paused,
rapid seeks, publication while another read is queued, episode replacement and
disposal during a read. Tests assert cue and word selection from media time.

New routing tests reproduce a real `PlayableMedia.toJson`/`fromJson` round trip,
verify that its flag is absent, and confirm podcast routing after library load.
They also reject a song at the same path and an unrelated episode carrying a
misleading display flag.

Focused validation includes the existing caption timeline, identity,
authoritative renderer, music lyric clock and playback seek-slider suites.
An additional handler test verifies a native position differing from the last
broadcast, rejects an unrelated source and reads the result of a paused seek.
Final analysis reports no issues. Profile and release APK builds completed.
Formatting checks and `git diff --check` pass.

The focused command completed with **41 tests passed**. Raw output is
`build/perf/podcast-seek/all-focused-tests.log`. No full-suite pass is claimed;
the earlier broad-suite failures are outside this change.

## Physical device and caption preparation

Device: Redmi 23129RA5FL, Android 15, serial `e13e023d`.
Artifacts: ignored `build/perf/podcast-seek/`.

The existing English auto-generated caption sidecar had 4,312 cues but lacked
the identity record required by the current parser. The existing Refresh
Captions workflow fetched the same English auto-generated track (`a.en`),
producing a validated JSON3 record for video `R3a6Ds5fjbw`. Validation was not
disabled. The podcast audio was retained: MP3, 320,000 bit/s, 44,100 Hz,
8,116.883447 seconds according to ffprobe. No download, re-encoding, database
clear or uninstall was used.
The original and post-refresh audio SHA-256 both equal
`89032f58530dcb0337e0ea4be824783446fd759037b819226b477afaaa6a7654`.
The second saved episode (`jrb8kR-Uw7c`, 4,241 cues) was refreshed through the
same existing workflow to its English auto-generated `a.en` track. Both saved
caption documents now include validated source identities; audio was not
downloaded again. Original caption JSON snapshots remain in the ignored
investigation artifacts.

The rebuilt profile app was exercised with the saved standard-engine setting
(`media3Engine=false`), including a process-restored paused session, paused
forward/backward timeline taps, a caption-line tap, playing forward/backward
seeks and three rapid timeline taps. Caption text followed each new position.
Paused examples landed at 1:39:50 and 29:17; the rapid sequence ended at
1:07:38. The source-checked native clock reported the same positions.

Eleven captured `MUSES_CAPTION_SEEK` samples independently matched the latest
active interval and word in the downloaded JSON, including all captured seek
destinations. Results are in `native-sample-comparison.json`; raw logs are in
`native-seek-samples.txt`. This is evidence for media-clock synchronization,
not an acoustic measurement of speaker latency.

Relevant physical captures are
[restored paused captions](../../build/perf/podcast-seek/active-engine-paused-captions.png),
[paused forward seek](../../build/perf/podcast-seek/paused-forward.png) and
[paused backward seek](../../build/perf/podcast-seek/paused-backward.png).
Those diagnostic captures preceded the final separator-only display fix;
the ordinary release is checked separately below.

## Installed release

`adb install -r` succeeded for the final ordinary release. Application ID remains
`com.musesapp.muses`, version code 2004. First-install time remains
`2026-12-10 15:03:55`; installed data was not cleared. Playback restored paused.
The release renders correctly spaced captions immediately in the restored
paused session; see the [final release screenshot](../../build/perf/podcast-seek/final-release-caption-view.png).
An additional backward timeline tap in the installed release moved to 29:17,
updated the displayed caption and retained paused playback. See the
[release seek verification](../../build/perf/podcast-seek/final-release-seek-verified.png).
The Rust APK packaging audit passes for ARM64 and ARMv7. Diagnostic seek/frame
logging is disabled in this ordinary release.

APK: `build/app/outputs/flutter-apk/app-release.apk`.
SHA-256: `d0498c56ed099167d1fc0aa6edca5ed0e8663ddbf7ea7408a9dd6978e70efb85`.
Build, analyzer, test, installation and sample-comparison logs are retained in
`build/perf/podcast-seek/`.

The restored-session routing defect and native-read race are confirmed code
defects. Automated timing checks establish selection against the native media
clock; they do not constitute an acoustic measurement of speaker output or
prove every source caption transcript is semantically aligned with speech.

## Changed files

- `lib/features/podcasts/application/podcast_caption_sync_engine.dart`: serialize
  and invalidate reads across seeks; publish selection and clock together.
- `lib/features/podcasts/application/podcast_caption_timeline.dart`: retain exact
  source cue separators in timed display chunks.
- `lib/features/podcasts/application/podcasty_import_provider.dart`: identify the
  current imported episode from library ownership.
- `lib/features/podcasts/presentation/widgets/podcast_caption_section.dart`:
  selected-engine reads, seek refreshes, clock notifications and opt-in logs.
- `lib/screens/now_playing_screen.dart`: use library identity for caption routing.
- `lib/services/music_player_service.dart`: source-checked deck position API.
- `lib/providers/music_player_provider.dart`: controller access to that API.
- `test/podcast_caption_seek_clock_test.dart`: asynchronous clock regressions.
- `test/podcast_caption_restore_routing_test.dart`: restored routing regressions.
- `test/music_player_caption_position_test.dart`: selected-engine read coverage.
- `test/podcast_caption_timeline_test.dart`: separator/timestamp regression.
- This report. Other pre-existing dirty and untracked work is retained.
