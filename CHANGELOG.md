# Changelog

## [1.3.0] - 2026-12-22

### Added

- **In-app updates**: Muses checks GitHub Releases at launch and on resume, at most once every six hours, plus a daily background check. A Home banner and **Settings > About > App Updates** show new versions, let you check manually, download a signed update with progress, and install it after Android's approval.
- Updates are verified before installation: the signed update manifest, the APK's SHA-256 checksum and its signing certificate must match. Partial downloads are discarded if Muses is closed mid-transfer.
- Optional update notifications. Muses asks for notification permission only when you turn them on.
- **Edit Home** can show or hide the All-Time Replay card in Top Picks for You.

### Improved

- **All-Time Replay** is available from day one. It no longer waits 14 days after installation.
- The clearest Liquid Glass setting now drops frost, blur and tint for truly clear bars, while keeping refraction and rim lighting.
- Mini player titles and controls keep a soft shadow on clear Liquid Glass, so they stay readable over bright or busy artwork.
- Smoother refraction on narrow glass bars.

### Fixed

- Stationary glass now refracts correctly before its parent moves.
- Mini player content is clipped to its rounded glass shape.

## [1.2.0] - 2026-12-18

### Added

- Choose **New Music Player** under Settings > Appearance > Full Screen Music Player Style. The original Muses Music Player stays selected by default.
- See edge-to-edge artwork, a background drawn from the cover, audio format badges and a dismissal handle that returns on touch.
- Watch the cover, title and artist move into the header when opening Lyrics or Queue and expand again on return.

### Improved

- Change player styles without rebuilding the playback session. Muses remembers your selection.
- Applying a manual metadata match replaces existing tags, including album art and lyrics, in the original writable file. Missing fields can clear previous values.
- The permanent deletion prompt for local tracks makes clear that the files will be removed from storage.

### Fixed

- Keep edited songs in their indexed folder and refresh matching queue entries, even when playback and library IDs differ.
- Clear stale artwork and song details after replacing metadata.
- Keep movies with audio tracks out of music scans even when renamed as M4A. Single-frame M4A posters remain supported.

### Performance

- Reuse the full-size artwork decode between the mini player and the immersive player.
- Write lyrics with the other tags in one operation when applying a metadata match.

### Stability

- Verify saved Android document bytes and attempt to restore a private backup if the write fails after opening the output.

### Android Compatibility

- Use an indexed folder's existing write permission when Android blocks direct file edits or deletions. A lost permission alone no longer counts as a successful deletion.

## [1.1.0] - 2026-12-16

### Added

- **Share Song cards**: From the player's menu or a song's details, make a 9:16 story card with the album artwork, adjust its style, and save it or share it to Instagram Stories or another compatible app.
- **All-Time Replay**: Your most-played songs of all time, ranked by play count, now lead Home's *Top Picks for You* and open a full Replay page you can share as a card.
- **Search Metadata**: The player's menu can look up the playing song's title, artist, album, artwork and lyrics online and apply them. Tags are written without re-encoding the audio, the song updates in the queue without interrupting playback, and other apps can read the new tags when they rescan the file.

### Improved

- **Folder search**: The sheet reuses its navigation state as the keyboard opens and closes. Results show each song's artwork, the sheet covers the tab bar and mini player instead of sitting under them, and it rests directly on the keyboard without reaching under the status bar.
- **Settings search**: Typing in Settings search no longer rebuilds the whole Settings page while the keyboard moves.

### Fixed

- **Saving tags on some storage folders**: Where Android blocks a temporary file next to the song, tags are now written in place with a rollback if the write fails.
- **Snackbars over the tab bar**: A message shown just above the tab bar is no longer covered by the bar's glass.

## [1.0.0] - 2026-12-15

### Added

- **First official Muses Android release (`com.musesapp.muses`, `1.0.0+1`)**: Standalone Android music player with local library browsing (folders, albums, artists, genres, playlists, favourites), radio, podcasts, offline episode downloads, synchronized lyrics and captions, Media3/Oboe playback, and Liquid Glass / Material themes.
- **Production release signing enforcement**: Gradle release tasks validate `android/key.properties`, keystore existence, credentials, alias, and reject Android debug certificates before building.
- **Setup folder picker state recovery**: Persists Android setup folder selection across process recreation with Kotlin unit test coverage.

### Fixed

- **Startup tab and theme persistence**: Preserves saved Material theme selections while defaulting new installs to Muses Liquid Glass, and prevents invalid `PageController` index initialization when Search is the saved startup tab.
- **Android touch targets**: Expands touch targets for Muses accent swatches and the glass back button without altering their visual geometry.
- **FFmpeg AC-4 native build**: Pins the maintained FFmpeg 6.0.1 branch with SHA-256 archive verification for `arm64-v8a` and `armeabi-v7a`.
