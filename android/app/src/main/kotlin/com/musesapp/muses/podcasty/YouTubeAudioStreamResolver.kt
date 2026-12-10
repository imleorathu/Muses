package com.musesapp.muses.podcasty

import android.content.Context
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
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

/** Calls the supplied youtube-dl package on an IO coroutine; no shell process. */
class YouTubeAudioStreamResolver(private val context: Context) {
    private val lock = Mutex()
    private val cache = LinkedHashMap<String, ResolvedYouTubeAudioStream>()

    class ResolveError(message: String, cause: Throwable?) : Exception(message, cause)

    suspend fun resolve(
        videoId: String,
        preferredAudioTrackId: String? = null,
        audioTrackHints: List<InnerTubeAudioTrackHint> = emptyList(),
    ): Result<ResolvedYouTubeAudioStream> = withContext(Dispatchers.IO) {
        val key = "$videoId:${preferredAudioTrackId.orEmpty()}"
        lock.withLock {
            cache[key]?.takeIf { !it.isExpired() }?.let { return@withContext Result.success(it) }
            runCatching {
                if (!Python.isStarted()) Python.start(AndroidPlatform(context.applicationContext))
                val raw = Python.getInstance().getModule("muses_youtube_dl")
                    .callAttr("analyze", videoId, preferredAudioTrackId).toString()
                val json = JSONObject(raw)
                val language = json.optString("language").takeIf { it.isNotBlank() }
                val formats = json.getJSONArray("availableFormats")
                val tracks = (0 until formats.length()).mapNotNull { index ->
                    val format = formats.optJSONObject(index) ?: return@mapNotNull null
                    val id = format.optString("id").takeIf { it.isNotBlank() } ?: return@mapNotNull null
                    val lang = format.optString("language").takeIf { it.isNotBlank() }
                    YouTubeAudioTrackOption(
                        trackId = id, languageCode = lang,
                        displayName = lang ?: "Original audio",
                        kind = YouTubeAudioTrackKind.UNKNOWN,
                        isOriginal = lang == null || lang == language,
                        isAutoDubbed = false, isDubbed = false,
                        bestBitrateKbps = format.optInt("abr"),
                        codec = json.optString("codec"),
                        mimeType = "audio/${format.optString("ext", "mp4")}",
                    )
                }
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
}
