# Upstream v1.10.2 → Kotlin port notes

| Upstream TypeScript | Native Android port |
|---|---|
| `getSubtitles({ videoID, lang })` | `YouTubeCaptionExtractor.getSubtitles(videoUrlOrId, lang)` |
| `getVideoDetails({ videoID, lang })` | `YouTubeCaptionExtractor.getVideoDetails(videoUrlOrId, lang)` |
| `Subtitle { start, dur, text }` | `Subtitle(start, dur, text)` |
| `VideoDetails { title, description, subtitles }` | `VideoDetails` also includes video ID, language metadata, and warning state |
| `fetch()` | OkHttp synchronous calls executed on `Dispatchers.IO` |
| `he` + `striptags` | Android `Html.fromHtml()` for tag removal and entity decoding |
| `JSON.parse` | `org.json.JSONObject` / `JSONArray` |
| TypeScript sample | Jetpack Compose Android sample UI |

The port keeps the upstream v1.10.2 client profile order, language-track preference order, JSON3 event parsing, and output timing model. It intentionally does not port custom proxy transport or the upstream sample Cloudflare/Next.js deployment code.
