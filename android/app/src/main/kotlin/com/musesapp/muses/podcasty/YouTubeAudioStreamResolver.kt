package com.musesapp.muses.podcasty

import android.content.Context
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

enum class YouTubeAudioTrackKind { ORIGINAL, DUBBED, AUTO_DUBBED, DESCRIPTIVE, SECONDARY, UNKNOWN }

data class YouTubeAudioTrackOption(
    val trackId: String, val languageCode: String?, val displayName: String,
    val kind: YouTubeAudioTrackKind, val isOriginal: Boolean,
    val isAutoDubbed: Boolean, val isDubbed: Boolean,
    val bestBitrateKbps: Int, val codec: String, val mimeType: String,
    val youTubeTrackId: String? = null, val bestFormatId: String? = null,
)

/**
 * Several audio tracks exist and none is marked as the original: the person
 * must choose. Muses never downloads a guessed track.
 */
class AudioTrackChoiceRequired(val tracks: List<YouTubeAudioTrackOption>) : Exception(
    "This video has several audio languages and YouTube does not say which one is the " +
        "original. Choose the original audio language and try again.",
)

data class ResolvedYouTubeAudioStream(
    val videoId: String, val url: String, val mimeType: String,
    val codec: String, val bitrateKbps: Int, val durationMs: Long,
    val title: String, val channelName: String, val thumbnailUrl: String?,
    /** The chosen track's key, which [YouTubeAudioStreamResolver.resolve] accepts back. */
    val audioTrackId: String?, val audioLanguageCode: String?,
    val audioTrackDisplayName: String?, val isOriginalAudio: Boolean,
    val isAutoDubbed: Boolean, val availableTracks: List<YouTubeAudioTrackOption>,
    val description: String = "", val uploadDate: String? = null,
    val userAgent: String? = null,
    val httpHeaders: Map<String, String> = emptyMap(),
    val resolvedAtEpochMs: Long = System.currentTimeMillis(),
    /** The format of the chosen track that is downloaded. */
    val formatId: String? = null,
    /** YouTube's own id of the chosen track, such as "en.4", when it has one. */
    val youTubeAudioTrackId: String? = null,
    val audioTrackKind: YouTubeAudioTrackKind = YouTubeAudioTrackKind.UNKNOWN,
    /** The original recording's language, only when the source states it. */
    val originalLanguageCode: String? = null,
    /** How the track was identified: source_marked_original, single_track, user_selected or original_unverified. */
    val selectionReason: String? = null,
    /** True when several tracks exist and none is marked original; [url] is then empty. */
    val needsAudioTrackChoice: Boolean = false,
) {
    fun isExpired(nowMs: Long = System.currentTimeMillis()): Boolean =
        nowMs - resolvedAtEpochMs >= 25L * 60L * 1000L
    val publishedAtMs: Long?
        get() = uploadDate?.takeIf { it.matches(Regex("[0-9]{8}")) }?.let { date ->
            runCatching {
                SimpleDateFormat("yyyyMMdd", Locale.US).apply {
                    isLenient = false
                    timeZone = TimeZone.getTimeZone("UTC")
                }.parse(date)?.time
            }.getOrNull()
        }
}

data class PlaylistItemInfo(
    val videoId: String,
    val title: String,
    val channelName: String,
    val durationMs: Long,
    val thumbnailUrl: String?,
    val url: String,
)

data class PlaylistInfo(
    val playlistId: String,
    val playlistTitle: String,
    val playlistChannel: String,
    val playlistThumbnail: String?,
    val itemCount: Int,
    val items: List<PlaylistItemInfo>,
)

class ResolveError(message: String, cause: Throwable?) : Exception(message, cause)

/** Calls the supplied youtube-dl package on an IO coroutine; no shell process. */
class YouTubeAudioStreamResolver(private val context: Context) {
    private val lock = Mutex()
    private val cache = LinkedHashMap<String, ResolvedYouTubeAudioStream>()

    suspend fun resolve(
        videoId: String,
        preferredAudioTrackId: String? = null,
        audioTrackHints: List<InnerTubeAudioTrackHint> = emptyList(),
        forceRefresh: Boolean = false,
    ): Result<ResolvedYouTubeAudioStream> = withContext(Dispatchers.IO) {
        val key = "$videoId:${preferredAudioTrackId.orEmpty()}"
        lock.withLock {
            if (forceRefresh) cache.remove(key)
            cache[key]?.takeIf { !it.isExpired() }?.let { return@withContext Result.success(it) }
            runCatching {
                var stream = analyze(videoId, preferredAudioTrackId)
                if (stream.needsAudioTrackChoice && preferredAudioTrackId == null) {
                    // A second reading of the source, YouTube's own player
                    // response, may mark the original where this one did not.
                    // Only an unambiguous mark of one language is taken.
                    val hintedOriginal = audioTrackHints
                        .filter { it.isOriginal && !it.isDubbed && !it.isDescriptive }
                        .mapNotNull { it.languageCode }
                        .distinct()
                        .singleOrNull()
                    val match = hintedOriginal?.let { code ->
                        stream.availableTracks.singleOrNull {
                            it.languageCode == code && it.kind == YouTubeAudioTrackKind.UNKNOWN
                        }
                    }
                    if (match != null) {
                        stream = analyze(videoId, match.trackId).let {
                            it.copy(
                                isOriginalAudio = true,
                                audioTrackKind = YouTubeAudioTrackKind.ORIGINAL,
                                originalLanguageCode = match.languageCode,
                                selectionReason = "player_response_marked_original",
                            )
                        }
                    }
                }
                android.util.Log.i(
                    "MusesPodcastAudio",
                    "$videoId tracks=${stream.availableTracks.joinToString { "${it.trackId}/${it.languageCode}/${it.kind}" }} " +
                        "selected=${stream.audioTrackId} format=${stream.formatId} kind=${stream.audioTrackKind} " +
                        "original=${stream.originalLanguageCode} reason=${stream.selectionReason} " +
                        "codec=${stream.codec} ${stream.bitrateKbps}kbps",
                )
                stream.also {
                    cache[key] = it
                    while (cache.size > 12) cache.remove(cache.keys.first())
                }
            }.recover { error ->
                // Wrap low-level exceptions with context before returning Result.failure
                val detail = when (error) {
                    is org.json.JSONException -> "Malformed YouTube response: ${error.message}"
                    is NoSuchMethodException -> "YouTube-DL bridge method not found: ${error.message}"
                    is ClassCastException -> "Unexpected response type from YouTube-DL: ${error.message}"
                    else -> error.message ?: error.javaClass.simpleName
                }
                throw ResolveError("Failed to resolve YouTube audio stream: $detail", error)
            }
        }
    }

    private fun analyze(videoId: String, preferredTrack: String?): ResolvedYouTubeAudioStream {
        if (!Python.isStarted()) Python.start(AndroidPlatform(context.applicationContext))
        val raw = Python.getInstance().getModule("muses_youtube_dl")
            .callAttr("analyze", videoId, preferredTrack).toString()
        val json = JSONObject(raw)
        fun JSONObject.text(name: String): String? =
            optString(name).takeUnless { isNull(name) || it.isBlank() || it == "null" }
        val formats = json.optJSONArray("audioTracks") ?: JSONArray()
        val tracks = (0 until formats.length()).mapNotNull { index ->
            val track = formats.optJSONObject(index) ?: return@mapNotNull null
            val key = track.text("key") ?: return@mapNotNull null
            val lang = track.text("languageCode")
            val languageName = lang?.let { code ->
                Locale.forLanguageTag(code).getDisplayName(Locale.getDefault())
                    .takeIf { it.isNotBlank() && it != code }
                    ?: code
            }
            val kind = trackKind(track.text("kind"))
            YouTubeAudioTrackOption(
                trackId = key, languageCode = lang,
                displayName = languageName ?: track.text("displayName") ?: "Language unavailable",
                kind = kind,
                isOriginal = kind == YouTubeAudioTrackKind.ORIGINAL,
                isAutoDubbed = kind == YouTubeAudioTrackKind.AUTO_DUBBED,
                isDubbed = kind == YouTubeAudioTrackKind.DUBBED || kind == YouTubeAudioTrackKind.AUTO_DUBBED,
                bestBitrateKbps = track.optInt("abr"),
                codec = track.text("codec") ?: "unknown",
                mimeType = "audio/${track.text("ext") ?: "mp4"}",
                youTubeTrackId = track.text("trackId"),
                bestFormatId = track.text("bestFormatId"),
            )
        }
        val needsChoice = json.optBoolean("needsAudioTrackChoice", false)
        return ResolvedYouTubeAudioStream(
            videoId = videoId, url = json.text("url").orEmpty(),
            mimeType = json.optString("mimeType", "audio/mp4"),
            codec = json.optString("codec", "unknown"),
            bitrateKbps = json.optInt("bitrateKbps"),
            durationMs = json.optLong("durationMs"),
            title = json.optString("title", "YouTube Podcast"),
            channelName = json.optString("channelName", "YouTube"),
            thumbnailUrl = json.text("thumbnailUrl"),
            audioTrackId = json.text("audioTrackKey"),
            audioLanguageCode = json.text("language"),
            audioTrackDisplayName = json.text("audioTrackDisplayName"),
            isOriginalAudio = !needsChoice && json.optBoolean("isOriginalAudio", false),
            isAutoDubbed = json.text("audioTrackKind") == "auto_dubbed",
            availableTracks = tracks,
            description = json.optString("description"),
            uploadDate = json.text("uploadDate"),
            userAgent = json.text("userAgent"),
            httpHeaders = json.optJSONObject("httpHeaders")?.let { headers ->
                headers.keys().asSequence().mapNotNull { key ->
                    headers.optString(key)?.let { key to it }
                }.toMap()
            } ?: emptyMap(),
            formatId = json.text("formatId"),
            youTubeAudioTrackId = json.text("audioTrackId"),
            audioTrackKind = trackKind(json.text("audioTrackKind")),
            originalLanguageCode = json.text("originalLanguage"),
            selectionReason = json.text("selectionReason"),
            needsAudioTrackChoice = needsChoice,
        )
    }

    private fun trackKind(value: String?): YouTubeAudioTrackKind = when (value) {
        "original" -> YouTubeAudioTrackKind.ORIGINAL
        "dubbed" -> YouTubeAudioTrackKind.DUBBED
        "auto_dubbed" -> YouTubeAudioTrackKind.AUTO_DUBBED
        "descriptive" -> YouTubeAudioTrackKind.DESCRIPTIVE
        "secondary" -> YouTubeAudioTrackKind.SECONDARY
        else -> YouTubeAudioTrackKind.UNKNOWN
    }

    /** Analyze a YouTube playlist URL and return playlist metadata with items. */
    suspend fun analyzePlaylist(playlistUrl: String): Result<PlaylistInfo> =
        withContext(Dispatchers.IO) {
            runCatching {
                if (!Python.isStarted()) Python.start(AndroidPlatform(context.applicationContext))
                val raw = Python.getInstance().getModule("muses_youtube_dl")
                    .callAttr("analyzePlaylist", playlistUrl, 50).toString()
                val json = JSONObject(raw)
                val playlistId = json.optString("playlistId").takeIf { it.isNotBlank() } ?: ""
                val playlistTitle = json.optString("playlistTitle", "YouTube Playlist")
                val playlistChannel = json.optString("playlistChannel", "YouTube")
                val playlistThumbnail = json.optString("playlistThumbnail").takeIf { it.isNotBlank() }
                val itemCount = json.optInt("itemCount", 0)

                val items = mutableListOf<PlaylistItemInfo>()
                val entries = json.getJSONArray("items")
                for (i in 0 until entries.length()) {
                    val item = entries.optJSONObject(i) ?: continue
                    val videoId = item.optString("videoId").takeIf { it.isNotBlank() } ?: continue
                    items += PlaylistItemInfo(
                        videoId = videoId,
                        title = item.optString("title", "Untitled"),
                        channelName = item.optString("channelName", playlistChannel),
                        durationMs = item.optLong("durationMs", 0L),
                        thumbnailUrl = item.optString("thumbnailUrl").takeIf { it.isNotBlank() },
                        url = item.optString("url", "https://www.youtube.com/watch?v=$videoId"),
                    )
                }

                PlaylistInfo(
                    playlistId = playlistId,
                    playlistTitle = playlistTitle,
                    playlistChannel = playlistChannel,
                    playlistThumbnail = playlistThumbnail,
                    itemCount = items.size,
                    items = items,
                )
            }.recover { error ->
                val detail = when (error) {
                    is org.json.JSONException -> "Malformed YouTube playlist response: ${error.message}"
                    is NoSuchMethodException -> "YouTube-DL bridge method not found: ${error.message}"
                    is ClassCastException -> "Unexpected response type from YouTube-DL: ${error.message}"
                    else -> error.message ?: error.javaClass.simpleName
                }
                throw ResolveError("Failed to analyze YouTube playlist: $detail", error)
            }
        }
}
