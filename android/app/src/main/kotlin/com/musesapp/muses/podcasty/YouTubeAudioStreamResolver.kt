/*
 * Muses — Integrated Podcasty YouTube Original-Audio Stream Resolver
 * Reused from Podcasty (https://github.com/imleorathu/Podcasty), GNU GPL v3.0,
 * powered by NewPipeExtractor (GPL-3.0-or-later).
 */
package com.musesapp.muses.podcasty

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.AgeRestrictedContentException
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException
import org.schabi.newpipe.extractor.exceptions.GeographicRestrictionException
import org.schabi.newpipe.extractor.exceptions.PaidContentException
import org.schabi.newpipe.extractor.exceptions.PrivateContentException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import java.io.IOException
import java.util.Locale
import java.util.concurrent.TimeUnit

enum class YouTubeAudioTrackKind {
    ORIGINAL,
    DUBBED,
    AUTO_DUBBED,
    DESCRIPTIVE,
    UNKNOWN,
}

data class YouTubeAudioTrackOption(
    val trackId: String,
    val languageCode: String?,
    val displayName: String,
    val kind: YouTubeAudioTrackKind,
    val isOriginal: Boolean,
    val isAutoDubbed: Boolean,
    val isDubbed: Boolean,
    val bestBitrateKbps: Int,
    val codec: String,
    val mimeType: String,
)

data class ResolvedYouTubeAudioStream(
    val videoId: String,
    val url: String,
    val mimeType: String,
    val codec: String,
    val bitrateKbps: Int,
    val durationMs: Long,
    val title: String,
    val channelName: String,
    val thumbnailUrl: String?,
    val audioTrackId: String?,
    val audioLanguageCode: String?,
    val audioTrackDisplayName: String?,
    val isOriginalAudio: Boolean,
    val isAutoDubbed: Boolean,
    val availableTracks: List<YouTubeAudioTrackOption>,
    val resolvedAtEpochMs: Long = System.currentTimeMillis(),
) {
    fun isExpired(nowMs: Long = System.currentTimeMillis()): Boolean =
        nowMs - resolvedAtEpochMs >= 25L * 60L * 1_000L
}

private data class AudioCandidate(
    val url: String,
    val mimeType: String,
    val formatRank: Int,
    val bitrateKbps: Int,
    val codec: String,
    val itag: Int,
    val trackId: String?,
    val languageCode: String?,
    val displayName: String?,
    val kind: YouTubeAudioTrackKind,
    val isAutoDubbed: Boolean,
) {
    val normalizedLanguage: String?
        get() = languageCode?.trim()?.replace('_', '-')?.lowercase(Locale.US)?.takeIf { it.isNotBlank() && it != "und" }
    val trackKey: String
        get() = trackId?.trim()?.takeIf { it.isNotBlank() }
            ?: normalizedLanguage?.let { "$it.${kind.name.lowercase(Locale.US)}" }
            ?: "default"
}

class YouTubeAudioStreamResolver(
    private val httpClient: OkHttpClient = defaultHttpClient(),
) {
    private val lock = Mutex()
    private val cache = LinkedHashMap<String, ResolvedYouTubeAudioStream>()

    @Volatile
    private var initialized = false

    suspend fun resolve(
        videoId: String,
        preferredAudioTrackId: String? = null,
        audioTrackHints: List<InnerTubeAudioTrackHint> = emptyList(),
    ): Result<ResolvedYouTubeAudioStream> = withContext(Dispatchers.IO) {
        val cleanId = videoId.trim()
        val cacheKey = "$cleanId::${preferredAudioTrackId?.trim()?.lowercase(Locale.US).orEmpty().ifBlank { "original" }}"
        lock.withLock {
            cache[cacheKey]?.takeIf { !it.isExpired() }?.let { return@withContext Result.success(it) }
        }

        runCatching {
            ensureInitialized()
            val canonicalUrl = "https://www.youtube.com/watch?v=$cleanId"
            val info = StreamInfo.getInfo(ServiceList.YouTube, canonicalUrl)
            val videoLangHint = info.languageInfo?.toLanguageTag()?.takeIf { it.isNotBlank() && it != "und" }
            val candidates = info.audioStreams
                .filter { stream ->
                    stream.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP &&
                        stream.isUrl &&
                        stream.content.isNotBlank()
                }
                .map { fromNewPipeStream(it, audioTrackHints) }

            if (candidates.isEmpty()) {
                throw IllegalStateException("This YouTube video has no audio-only stream available.")
            }

            val availableTracks = buildTrackOptions(candidates)
            val (chosen, isOrigConfirmed) = selectCandidate(
                candidates = candidates,
                preferredTrackId = preferredAudioTrackId,
                trackHints = audioTrackHints,
                videoLanguageHint = videoLangHint,
            )

            val thumbUrl = info.thumbnails.maxByOrNull { it.width }?.url
                ?: "https://i.ytimg.com/vi/$cleanId/hqdefault.jpg"

            val resolved = ResolvedYouTubeAudioStream(
                videoId = cleanId,
                url = chosen.url,
                mimeType = chosen.mimeType.ifBlank { "audio/mp4" },
                codec = chosen.codec,
                bitrateKbps = chosen.bitrateKbps,
                durationMs = info.duration.coerceAtLeast(0L) * 1_000L,
                title = info.name.orEmpty().ifBlank { "YouTube Podcast ($cleanId)" },
                channelName = info.uploaderName.orEmpty().ifBlank { "YouTube Channel" },
                thumbnailUrl = thumbUrl,
                audioTrackId = chosen.trackId,
                audioLanguageCode = chosen.languageCode,
                audioTrackDisplayName = chosen.displayName,
                isOriginalAudio = isOrigConfirmed,
                isAutoDubbed = chosen.isAutoDubbed || chosen.kind == YouTubeAudioTrackKind.AUTO_DUBBED,
                availableTracks = availableTracks,
            )

            lock.withLock {
                if (cache.size > 32) {
                    val oldest = cache.keys.firstOrNull()
                    if (oldest != null) cache.remove(oldest)
                }
                cache[cacheKey] = resolved
            }
            resolved
        }.recoverCatching { err ->
            throw mapException(err)
        }
    }

    private fun ensureInitialized() {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            NewPipe.init(OkHttpNewPipeDownloader(httpClient), Localization.fromLocale(Locale.US))
            initialized = true
        }
    }

    private fun fromNewPipeStream(
        stream: AudioStream,
        hints: List<InnerTubeAudioTrackHint>,
    ): AudioCandidate {
        val format = stream.format
        val mimeType = format?.mimeType ?: "audio/mp4"
        val formatRank = when (format) {
            MediaFormat.M4A -> 3
            MediaFormat.WEBMA_OPUS -> 2
            MediaFormat.WEBMA -> 1
            else -> 0
        }
        val codec = stream.codec.orEmpty().ifBlank {
            when (format) {
                MediaFormat.M4A -> "aac"
                MediaFormat.WEBMA_OPUS -> "opus"
                else -> ""
            }
        }
        val rawTrackId = stream.audioTrackId?.trim()?.ifBlank { null }
        val rawDisplay = stream.audioTrackName?.trim()?.ifBlank { null }
        val rawLang = stream.audioLocale?.toLanguageTag()?.takeIf { it.isNotBlank() && it != "und" }
            ?: rawTrackId?.substringBefore('.')?.takeIf { it.isNotBlank() }

        val hint = hints.firstOrNull { h ->
            (rawTrackId != null && h.trackId != null && rawTrackId.equals(h.trackId, ignoreCase = true)) ||
                (rawLang != null && h.languageCode != null && rawLang.equals(h.languageCode, ignoreCase = true))
        }

        val isAutoDubbed = rawDisplay?.contains("auto-dub", ignoreCase = true) == true ||
            hint?.isAutoDubbed == true

        val kind = when {
            stream.audioTrackType == AudioTrackType.ORIGINAL -> YouTubeAudioTrackKind.ORIGINAL
            hint?.isOriginal == true -> YouTubeAudioTrackKind.ORIGINAL
            isAutoDubbed -> YouTubeAudioTrackKind.AUTO_DUBBED
            stream.audioTrackType == AudioTrackType.DUBBED || hint?.isDubbed == true -> YouTubeAudioTrackKind.DUBBED
            stream.audioTrackType == AudioTrackType.DESCRIPTIVE || hint?.isDescriptive == true -> YouTubeAudioTrackKind.DESCRIPTIVE
            rawDisplay?.contains("original", ignoreCase = true) == true -> YouTubeAudioTrackKind.ORIGINAL
            rawDisplay?.contains("dub", ignoreCase = true) == true -> YouTubeAudioTrackKind.DUBBED
            else -> YouTubeAudioTrackKind.UNKNOWN
        }

        return AudioCandidate(
            url = stream.content,
            mimeType = mimeType,
            formatRank = formatRank,
            bitrateKbps = stream.averageBitrate.coerceAtLeast(0),
            codec = codec,
            itag = stream.itag,
            trackId = rawTrackId ?: hint?.trackId,
            languageCode = rawLang ?: hint?.languageCode,
            displayName = rawDisplay ?: hint?.displayName,
            kind = kind,
            isAutoDubbed = isAutoDubbed,
        )
    }

    private fun selectCandidate(
        candidates: List<AudioCandidate>,
        preferredTrackId: String?,
        trackHints: List<InnerTubeAudioTrackHint>,
        videoLanguageHint: String?,
    ): Pair<AudioCandidate, Boolean> {
        val comparator = compareBy<AudioCandidate>({ it.formatRank }, { it.bitrateKbps })

        // 1. Explicit user language/track selection
        if (!preferredTrackId.isNullOrBlank() && !preferredTrackId.equals("original", ignoreCase = true)) {
            val wanted = preferredTrackId.trim()
            val wantedLang = wanted.replace('_', '-').lowercase(Locale.US)
            val matching = candidates.filter { c ->
                c.trackKey.equals(wanted, ignoreCase = true) ||
                    c.trackId.equals(wanted, ignoreCase = true) ||
                    c.normalizedLanguage == wantedLang ||
                    c.normalizedLanguage?.substringBefore('-') == wantedLang.substringBefore('-')
            }
            if (matching.isNotEmpty()) {
                val best = matching.maxWithOrNull(comparator)!!
                return best to (best.kind == YouTubeAudioTrackKind.ORIGINAL)
            }
        }

        // 2. Source-confirmed ORIGINAL audio track (strictly avoiding auto-dubbed tracks)
        val originals = candidates.filter { it.kind == YouTubeAudioTrackKind.ORIGINAL }
        if (originals.isNotEmpty()) {
            return originals.maxWithOrNull(comparator)!! to true
        }

        // 3. Filter out dubbed / auto-dubbed / descriptive tracks
        val nonDubbed = candidates.filterNot {
            it.isAutoDubbed ||
                it.kind == YouTubeAudioTrackKind.AUTO_DUBBED ||
                it.kind == YouTubeAudioTrackKind.DUBBED ||
                it.kind == YouTubeAudioTrackKind.DESCRIPTIVE
        }
        if (nonDubbed.isNotEmpty()) {
            val origHint = trackHints.firstOrNull { it.isOriginal }
            if (origHint != null) {
                val hintMatched = nonDubbed.filter { c ->
                    (origHint.trackId != null && c.trackId.equals(origHint.trackId, ignoreCase = true)) ||
                        (origHint.languageCode != null && c.normalizedLanguage?.substringBefore('-')
                            .equals(origHint.languageCode.substringBefore('-'), ignoreCase = true))
                }
                if (hintMatched.isNotEmpty()) {
                    return hintMatched.maxWithOrNull(comparator)!! to true
                }
            }
            if (!videoLanguageHint.isNullOrBlank()) {
                val baseLang = videoLanguageHint.lowercase(Locale.US).substringBefore('-')
                val langMatched = nonDubbed.filter {
                    it.normalizedLanguage?.substringBefore('-') == baseLang
                }
                if (langMatched.isNotEmpty()) {
                    return langMatched.maxWithOrNull(comparator)!! to true
                }
            }
            return nonDubbed.maxWithOrNull(comparator)!! to true
        }

        // 4. Last resort fallback if YouTube only returned a single track
        return candidates.maxWithOrNull(comparator)!! to false
    }

    private fun buildTrackOptions(candidates: List<AudioCandidate>): List<YouTubeAudioTrackOption> {
        val comparator = compareBy<AudioCandidate>({ it.formatRank }, { it.bitrateKbps })
        val grouped = candidates.groupBy { it.trackKey }
        return grouped.values.mapNotNull { group ->
            val best = group.maxWithOrNull(comparator) ?: return@mapNotNull null
            val isOrig = best.kind == YouTubeAudioTrackKind.ORIGINAL ||
                (grouped.size == 1 && !best.isAutoDubbed && best.kind != YouTubeAudioTrackKind.DUBBED)
            val baseName = best.displayName?.takeIf { it.isNotBlank() }
                ?: best.languageCode?.let { Locale.forLanguageTag(it).getDisplayName(Locale.ENGLISH).ifBlank { it } }
                ?: "Original audio"
            val label = when {
                best.isAutoDubbed || best.kind == YouTubeAudioTrackKind.AUTO_DUBBED ->
                    if (baseName.contains("dub", ignoreCase = true)) baseName else "$baseName (Auto-dubbed)"
                best.kind == YouTubeAudioTrackKind.DUBBED ->
                    if (baseName.contains("dub", ignoreCase = true)) baseName else "$baseName (Dubbed)"
                isOrig ->
                    if (baseName.contains("original", ignoreCase = true)) baseName else "$baseName (Original)"
                else -> baseName
            }
            YouTubeAudioTrackOption(
                trackId = best.trackId ?: best.trackKey,
                languageCode = best.languageCode,
                displayName = label,
                kind = best.kind,
                isOriginal = isOrig,
                isAutoDubbed = best.isAutoDubbed || best.kind == YouTubeAudioTrackKind.AUTO_DUBBED,
                isDubbed = best.kind == YouTubeAudioTrackKind.DUBBED || best.kind == YouTubeAudioTrackKind.AUTO_DUBBED,
                bestBitrateKbps = best.bitrateKbps,
                codec = best.codec,
                mimeType = best.mimeType,
            )
        }.sortedWith(
            compareByDescending<YouTubeAudioTrackOption> { it.isOriginal }
                .thenBy { it.isAutoDubbed || it.isDubbed }
                .thenByDescending { it.bestBitrateKbps },
        )
    }

    private fun mapException(err: Throwable): Exception = when (err) {
        is AgeRestrictedContentException -> IllegalStateException("This YouTube video is age-restricted and cannot be imported.", err)
        is PrivateContentException -> IllegalStateException("This YouTube video is private and cannot be imported.", err)
        is PaidContentException -> IllegalStateException("This YouTube video requires payment or membership.", err)
        is GeographicRestrictionException -> IllegalStateException("This YouTube video is geo-restricted in your region.", err)
        is ContentNotAvailableException -> IllegalStateException("This YouTube video is unavailable.", err)
        is ReCaptchaException -> IllegalStateException("YouTube requested a verification challenge. Please try again later.", err)
        is IOException -> IllegalStateException("Network error while reaching YouTube: ${err.localizedMessage ?: "offline"}", err)
        is Exception -> err
        else -> IllegalStateException(err.message ?: "Failed to resolve YouTube audio stream.", err)
    }

    private class OkHttpNewPipeDownloader(
        private val client: OkHttpClient,
    ) : Downloader() {
        override fun execute(request: Request): Response {
            val method = request.httpMethod()
            val url = request.url()
            val data = request.dataToSend()
            val reqBody = when {
                data != null -> data.toRequestBody(null)
                method.equals("POST", ignoreCase = true) -> ByteArray(0).toRequestBody("application/json".toMediaTypeOrNull())
                else -> null
            }
            val builder = okhttp3.Request.Builder()
                .url(url)
                .method(method, reqBody)
                .header("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0")
            for ((name, values) in request.headers()) {
                builder.removeHeader(name)
                for (value in values) {
                    builder.addHeader(name, value)
                }
            }
            client.newCall(builder.build()).execute().use { res ->
                val body = res.body?.string().orEmpty()
                return Response(
                    res.code,
                    res.message,
                    res.headers.toMultimap(),
                    body,
                    res.request.url.toString(),
                )
            }
        }
    }

    companion object {
        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }
}
