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

enum class YouTubeAudioTrackKind { ORIGINAL, DUBBED, AUTO_DUBBED, DESCRIPTIVE, UNKNOWN }

data class YouTubeAudioTrackOption(
    val trackId: String, val languageCode: String?, val displayName: String,
    val kind: YouTubeAudioTrackKind, val isOriginal: Boolean,
    val isAutoDubbed: Boolean, val isDubbed: Boolean,
    val bestBitrateKbps: Int, val codec: String, val mimeType: String,
)

data class ResolvedYouTubeAudioStream(
    val videoId: String, val url: String, val mimeType: String,
    val codec: String, val bitrateKbps: Int, val durationMs: Long,
    val title: String, val channelName: String, val thumbnailUrl: String?,
    val audioTrackId: String?, val audioLanguageCode: String?,
    val audioTrackDisplayName: String?, val isOriginalAudio: Boolean,
    val isAutoDubbed: Boolean, val availableTracks: List<YouTubeAudioTrackOption>,
    val description: String = "", val uploadDate: String? = null,
    val userAgent: String? = null,
    val httpHeaders: Map<String, String> = emptyMap(),
    val resolvedAtEpochMs: Long = System.currentTimeMillis(),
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
                if (!Python.isStarted()) Python.start(AndroidPlatform(context.applicationContext))
                val raw = Python.getInstance().getModule("muses_youtube_dl")
                    .callAttr("analyze", videoId, preferredAudioTrackId).toString()
                val json = JSONObject(raw)
                val language = json.optString("language").takeUnless {
                    json.isNull("language") || it.isBlank() || it == "null"
                }
                val hintedLanguages = audioTrackHints.mapNotNull { it.languageCode }.distinct()
                val soleHint = audioTrackHints.firstOrNull()
                    ?.takeIf { hintedLanguages.size == 1 }
                val formats = json.getJSONArray("availableFormats")
                val tracks = (0 until formats.length()).mapNotNull { index ->
                    val format = formats.optJSONObject(index) ?: return@mapNotNull null
                    val id = format.optString("id").takeIf { it.isNotBlank() } ?: return@mapNotNull null
                    val formatLang = format.optString("language").takeUnless {
                        format.isNull("language") || it.isBlank() || it == "null"
                    }
                    val hint = formatLang?.let { code ->
                        audioTrackHints.firstOrNull { it.languageCode == code }
                    } ?: soleHint
                    val lang = formatLang ?: hint?.languageCode
                    val languageName = lang?.let { code ->
                        Locale.forLanguageTag(code).getDisplayName(Locale.getDefault())
                            .takeIf { it.isNotBlank() && it != code }
                            ?: code
                    }
                    val codec = format.optString("codec").takeUnless {
                        format.isNull("codec") || it.isBlank() || it == "null"
                    } ?: "unknown"
                    YouTubeAudioTrackOption(
                        trackId = id, languageCode = lang,
                        displayName = languageName ?: "Language unavailable",
                        kind = if (hint?.isAutoDubbed == true) YouTubeAudioTrackKind.AUTO_DUBBED
                            else if (hint?.isOriginal == true) YouTubeAudioTrackKind.ORIGINAL
                            else YouTubeAudioTrackKind.UNKNOWN,
                        isOriginal = hint?.isOriginal == true || (lang != null && lang == language),
                        isAutoDubbed = hint?.isAutoDubbed == true,
                        isDubbed = hint?.isDubbed == true,
                        bestBitrateKbps = format.optInt("abr"),
                        codec = codec,
                        mimeType = "audio/${format.optString("ext", "mp4")}",
                    )
                }.sortedByDescending { it.trackId == json.optString("formatId") }
                ResolvedYouTubeAudioStream(
                    videoId = videoId, url = json.getString("url"),
                    mimeType = json.optString("mimeType", "audio/mp4"),
                    codec = json.optString("codec", "unknown"),
                    bitrateKbps = json.optInt("bitrateKbps"),
                    durationMs = json.optLong("durationMs"),
                    title = json.optString("title", "YouTube Podcast"),
                    channelName = json.optString("channelName", "YouTube"),
                    thumbnailUrl = json.optString("thumbnailUrl").takeIf { it.isNotBlank() },
                    audioTrackId = json.optString("formatId"),
                    audioLanguageCode = language, audioTrackDisplayName = language,
                    isOriginalAudio = true, isAutoDubbed = false,
                    availableTracks = tracks,
                    description = json.optString("description"),
                    uploadDate = json.optString("uploadDate").takeIf { it.isNotBlank() },
                    userAgent = json.optString("userAgent").takeIf { it.isNotBlank() },
                    httpHeaders = json.optJSONObject("httpHeaders")?.let { headers ->
                        headers.keys().asSequence().mapNotNull { key ->
                            headers.optString(key)?.let { key to it }
                        }.toMap()
                    } ?: emptyMap(),
                ).also {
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
