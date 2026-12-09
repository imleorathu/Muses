# Third-Party Notices — Integrated Podcasty Engines

Muses integrates the podcast download, RSS/Atom feed parsing, YouTube original-audio resolution, and YouTube automatic caption extraction engines from **Podcasty** (`https://github.com/imleorathu/Podcasty`).

## Podcasty
- **Repository**: https://github.com/imleorathu/Podcasty
- **License**: GNU General Public License v3.0 (GPL-3.0)
- **Reused components**: `PodcastUrlDetector`, `RssAndAtomFeedParser`, `YouTubeUrlParser`, `YouTubeCaptionExtractor`, `YouTubeAudioStreamResolver`, `YouTubeMusicDownloadManager` (chunked HTTP Range downloader), and `PodcastAudioDownloader` (resumable HTTP Range downloader).

## NewPipeExtractor
- **Repository**: https://github.com/TeamNewPipe/NewPipeExtractor
- **Artifact**: `com.github.teamnewpipe:NewPipeExtractor:v0.27.1`
- **License**: GNU General Public License v3.0 or later (GPL-3.0-or-later)
- **Usage**: On-device resolution of YouTube audio-only progressive streams and original audio language tracks for user-supplied podcast URLs.

## youtube-caption-extractor (Kotlin Port)
- **Origin**: `devhims/youtube-caption-extractor` v1.10.2 (ported to Kotlin in Podcasty)
- **License**: MIT License
- **Usage**: On-device extraction of public YouTube creator and auto-generated `json3` caption tracks.

## OkHttp
- **Repository**: https://github.com/square/okhttp
- **Artifact**: `com.squareup.okhttp3:okhttp:4.12.0`
- **License**: Apache License, Version 2.0
