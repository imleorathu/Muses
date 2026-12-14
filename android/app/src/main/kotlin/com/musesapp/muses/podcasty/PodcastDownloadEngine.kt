/*
 * Muses — Integrated Podcasty Podcast Download & Caption Orchestration Engine
 * Reused from Podcasty's YouTubeMusicDownloadManager (yt-dlp HttpFD chunked Range downloader)
 * and PodcastAudioDownloader (resumable HTTP Range downloader), GNU GPL v3.0.
 */
package com.musesapp.muses.podcasty

import org.json.JSONObject

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.StatFs
import android.media.MediaMetadataRetriever
import com.antonkarpenko.ffmpegkit.FFmpegKit
import com.antonkarpenko.ffmpegkit.ReturnCode
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.ByteArrayOutputStream
import java.io.RandomAccessFile
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.random.Random

data class PodcastImportProgressEvent(
    val jobId: String,
    val stageIndex: Int, // 1..10
    val stageName: String,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val speedBytesPerSec: Long = 0L,
    val fraction: Double = 0.0,
    val status: String = "running", // running, completed, failed, cancelled
    val errorMessage: String? = null,
    val resultPayload: Map<String, Any?>? = null,
    /// What the import is doing, as one of [PodcastImportState]; the app words it.
    val state: String? = null,
    /// Which part of the import the event is about: job, audio, captions or artwork.
    val track: String = "job",
    /// Measured progress of [track] from 0 to 1, or null when it is not known.
    val trackFraction: Double? = null,
)

/// The technical states of a podcast import, sent with progress events.
object PodcastImportState {
    const val ANALYZING = "ANALYZING"
    const val PREPARING_AUDIO = "PREPARING_AUDIO"
    const val EXTRACTING_CAPTIONS = "EXTRACTING_CAPTIONS"
    const val CAPTIONS_READY = "CAPTIONS_READY"
    const val CAPTIONS_UNAVAILABLE = "CAPTIONS_UNAVAILABLE"
    const val PROCESSING_ARTWORK = "PROCESSING_ARTWORK"
    const val ARTWORK_READY = "ARTWORK_READY"
    const val SAVING_EPISODE = "SAVING_EPISODE"
    const val VERIFYING_FILES = "VERIFYING_FILES"
    const val READY_FOR_OFFLINE_PLAYBACK = "READY_FOR_OFFLINE_PLAYBACK"
}

/// Category of import error for user-friendly messaging.
enum class ImportErrorCategory {
    INVALID_URL,
    UNSUPPORTED_CONTENT,
    METADATA_EXTRACTION_FAILURE,
    NETWORK_FAILURE,
    AUDIO_EXTRACTION_FAILURE,
    AUDIO_DOWNLOAD_FAILURE,
    CAPTION_EXTRACTION_FAILURE,
    CAPTION_PARSING_FAILURE,
    STORAGE_PERMISSION_FAILURE,
    INSUFFICIENT_STORAGE,
    DATABASE_INSERTION_FAILURE,
    PLAYBACK_INITIALIZATION_FAILURE,
    UNKNOWN,
}

data class PodcastImportResult(
    val episodeId: String,
    val podcastId: String,
    val title: String,
    val channelName: String,
    val description: String,
    val sourceUrl: String,
    val sourceType: String,
    val videoId: String?,
    val localAudioPath: String,
    val artworkPath: String?,
    val durationMs: Long,
    val publishedAtMs: Long,
    val audioLanguage: String?,
    val captionLanguage: String?,
    val captionPath: String?,
    val captionFormat: String?,
    val captionCueCount: Int,
    val captionWarning: String?,
    val fileSizeBytes: Long,
    val sourceAudioCodec: String? = null,
    val finalMp3Bitrate: Int? = null,
    val audioDownloadDurationMs: Long? = null,
    val captionExtractionDurationMs: Long? = null,
    /** Language of the original recording, only when the source states it. */
    val originalAudioLanguage: String? = null,
    /** Key of the downloaded audio track (YouTube's id, such as "en.4", when it has one). */
    val audioTrackId: String? = null,
    val audioFormatId: String? = null,
    /** original, dubbed, auto_dubbed, descriptive, secondary or unknown. */
    val audioTrackKind: String? = null,
    val isOriginalAudio: Boolean? = null,
    val audioSelectionReason: String? = null,
    val sourceAudioBitrateKbps: Int? = null,
    val finalAudioCodec: String? = null,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "episodeId" to episodeId,
        "podcastId" to podcastId,
        "title" to title,
        "channelName" to channelName,
        "description" to description,
        "sourceUrl" to sourceUrl,
        "sourceType" to sourceType,
        "videoId" to videoId,
        "localAudioPath" to localAudioPath,
        "artworkPath" to artworkPath,
        "durationMs" to durationMs,
        "publishedAtMs" to publishedAtMs,
        "audioLanguage" to audioLanguage,
        "captionLanguage" to captionLanguage,
        "captionPath" to captionPath,
        "captionFormat" to captionFormat,
        "captionCueCount" to captionCueCount,
        "captionWarning" to captionWarning,
        "fileSizeBytes" to fileSizeBytes,
        "sourceAudioCodec" to sourceAudioCodec,
        "finalMp3Bitrate" to finalMp3Bitrate,
        "audioDownloadDurationMs" to audioDownloadDurationMs,
        "captionExtractionDurationMs" to captionExtractionDurationMs,
        "originalAudioLanguage" to originalAudioLanguage,
        "audioTrackId" to audioTrackId,
        "audioFormatId" to audioFormatId,
        "audioTrackKind" to audioTrackKind,
        "isOriginalAudio" to isOriginalAudio,
        "audioSelectionReason" to audioSelectionReason,
        "sourceAudioBitrateKbps" to sourceAudioBitrateKbps,
        "finalAudioCodec" to finalAudioCodec,
    )
}

data class PlaylistImportItemResult(
    val videoId: String,
    val title: String,
    val channelName: String,
    val localAudioPath: String?,
    val artworkPath: String?,
    val captionPath: String?,
    val durationMs: Long,
    val status: String, // completed, failed, skipped
    val errorMessage: String?,
)

data class PlaylistImportResult(
    val playlistId: String,
    val playlistTitle: String,
    val totalItems: Int,
    val completedItems: Int,
    val failedItems: Int,
    val itemResults: List<PlaylistImportItemResult>,
)

class PodcastDownloadEngine(
    private val context: Context,
    private val captionExtractor: YouTubeCaptionExtractor = YouTubeCaptionExtractor(),
    private val streamResolver: YouTubeAudioStreamResolver = YouTubeAudioStreamResolver(context),
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build(),
) {
    // Bounded concurrency: at most 2 simultaneous podcast imports
    private val concurrencySemaphore = Semaphore(2)
    private val captionRequestLock = Any()
    private val captionFilesLock = Any()
    private val captionRequests = mutableMapOf<String, Long>()
    private var captionRequestSerial = 0L

    /// Four connections at once: enough to fill a phone's line against
    /// YouTube's per-connection rate, few enough to leave the rest of the app
    /// and the network responsive.
    private val rangeDownload = ParallelRangeDownload(httpClient, workers = 4)

    private val rootDir: File by lazy {
        File(context.filesDir, "muses_podcasts").apply { mkdirs() }
    }
    private val audioDir: File by lazy { File(rootDir, "audio").apply { mkdirs() } }
    private val artworkDir: File by lazy { File(rootDir, "artwork").apply { mkdirs() } }
    private val captionsDir: File by lazy { File(rootDir, "captions").apply { mkdirs() } }
    private val tmpDir: File by lazy { File(rootDir, "tmp").apply { mkdirs() } }

    /** Episodes saved before imports wrote seekable files get exact seeking too. */
    fun repairSavedEpisodeSeeking() {
        audioDir.listFiles { file -> file.extension.equals("mp3", true) }?.forEach { file ->
            runCatching { disableCbrSeekTable(file) }
                .onSuccess { if (it) android.util.Log.i("MusesPodcastImport", "seek table disabled: ${file.name}") }
                .onFailure { android.util.Log.w("MusesPodcastImport", "seek repair failed: ${file.name}: ${it.message}") }
        }
    }

    suspend fun importYouTube(
        jobId: String,
        urlOrVideoId: String,
        preferredAudioTrackId: String?,
        preferredCaptionLanguage: String?,
        preferredCaptionTrackId: String? = null,
        extractCaptions: Boolean,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ): PodcastImportResult = concurrencySemaphore.withPermit {
        withContext(Dispatchers.IO) {
            ensureMinimumFreeSpace()
            val videoId = YouTubeUrlParser.extractVideoId(urlOrVideoId)
            val canonicalUrl = "https://www.youtube.com/watch?v=$videoId"
            val importStarted = System.currentTimeMillis()
            fun log(message: String) = android.util.Log.i(
                "MusesPodcastImport",
                "$jobId +${System.currentTimeMillis() - importStarted} ms $message",
            )
            fun emit(
                stageIndex: Int,
                stageName: String,
                state: String,
                track: String = "job",
                trackFraction: Double? = null,
                downloadedBytes: Long = 0L,
                totalBytes: Long = 0L,
                speedBytesPerSec: Long = 0L,
                status: String = "running",
                resultPayload: Map<String, Any?>? = null,
            ) = onProgress(
                PodcastImportProgressEvent(
                    jobId = jobId,
                    stageIndex = stageIndex,
                    stageName = stageName,
                    downloadedBytes = downloadedBytes,
                    totalBytes = totalBytes,
                    speedBytesPerSec = speedBytesPerSec,
                    status = status,
                    resultPayload = resultPayload,
                    state = state,
                    track = track,
                    trackFraction = trackFraction,
                ),
            )

            emit(1, "Checking YouTube URL...", PodcastImportState.ANALYZING)
            coroutineScope {
                // Metadata, the audio stream and the caption track list come from
                // the same player response, which analysing the URL already read
                // and cached; none of them waits for another here.
                val inspectedDeferred = async { runCatching { captionExtractor.inspectVideo(videoId) }.getOrNull() }
                var captionDurationMs = 0L
                val captionDeferred = async {
                    if (!extractCaptions) {
                        null to null
                    } else {
                        // The caption track list comes from the same metadata read.
                        inspectedDeferred.await()
                        val captionStarted = System.currentTimeMillis()
                        log("captions started")
                        emit(5, "Extracting captions", PodcastImportState.EXTRACTING_CAPTIONS, track = "captions")
                        runCatching {
                            captionExtractor.extractCaptions(videoId, preferredCaptionLanguage, preferredCaptionTrackId)
                        }.also {
                            captionDurationMs = System.currentTimeMillis() - captionStarted
                            log("captions finished in $captionDurationMs ms")
                        }.fold(
                            onSuccess = { it to if (it == null) "Captions were empty. Retry captions from the episode menu." else null },
                            onFailure = {
                                if (it is CancellationException) throw it
                                null to (it.message ?: "Captions could not be downloaded. Retry captions from the episode menu.")
                            },
                        ).also { (captions, _) ->
                            emit(
                                5,
                                "Captions extracted",
                                if (captions != null) PodcastImportState.CAPTIONS_READY else PodcastImportState.CAPTIONS_UNAVAILABLE,
                                track = "captions",
                            )
                        }
                    }
                }
                val inspected = inspectedDeferred.await()
                val stream = streamResolver.resolve(
                    videoId = videoId,
                    preferredAudioTrackId = preferredAudioTrackId,
                    audioTrackHints = inspected?.audioTrackHints.orEmpty(),
                ).getOrElse { error ->
                    val detail = error.message ?: error.javaClass.simpleName
                    throw IllegalStateException("Audio stream resolution failed: $detail")
                }
                // Never download a track whose identity is unknown among several.
                if (stream.needsAudioTrackChoice) throw AudioTrackChoiceRequired(stream.availableTracks)
                log(
                    "audio stream resolved: track=${stream.audioTrackId} kind=${stream.audioTrackKind} " +
                        "format=${stream.formatId} ${stream.codec} ${stream.mimeType} ${stream.bitrateKbps} kbps " +
                        "original=${stream.originalLanguageCode} reason=${stream.selectionReason}",
                )
                val title = inspected?.title?.takeIf { it.isNotBlank() } ?: stream.title
                val channel = inspected?.channelName?.takeIf { it.isNotBlank() } ?: stream.channelName
                val description = inspected?.description?.takeIf { it.isNotBlank() } ?: stream.description
                val durationMs = inspected?.durationMs?.takeIf { it > 0L } ?: stream.durationMs
                val thumbUrl = inspected?.thumbnailUrl ?: stream.thumbnailUrl

                check(StatFs(rootDir.absolutePath).availableBytes > durationMs * 56L + 16L * 1024L * 1024L) {
                    "Insufficient storage for high-quality MP3 processing. Free some space and retry."
                }
                val ext = resolveAudioExtension(stream.mimeType, null)
                val safeBase = buildSafeBaseName(title, videoId)
                val sourceAudioFile = File(tmpDir, "$safeBase.source.$ext")
                val finalAudioFile = File(audioDir, "$safeBase.mp3")
                val partAudioFile = File(tmpDir, "$safeBase.$ext.part")

                val artworkDeferred = async {
                    emit(6, "Processing artwork", PodcastImportState.PROCESSING_ARTWORK, track = "artwork")
                    downloadArtwork(safeBase, thumbUrl).also {
                        log("artwork ready: ${it != null}")
                        emit(6, "Artwork processed", PodcastImportState.ARTWORK_READY, track = "artwork")
                    }
                }

                // Stage 4: download the audio-only stream, and encode it to MP3
                // while it downloads when its container can be read front to back.
                val audioStarted = System.currentTimeMillis()
                log("audio started")
                val needsEncode = !stream.codec.equals("mp3", ignoreCase = true)
                val pendingMp3 = File(tmpDir, "${finalAudioFile.name}.encoding.mp3")
                var downloadFraction = 0.0
                var encodedFraction = 0.0
                fun emitAudio(downloaded: Long, total: Long, speed: Long) {
                    // The audio is ready as far as both steps have reached.
                    val ready = if (needsEncode) minOf(downloadFraction, encodedFraction) else downloadFraction
                    emit(
                        4, "Preparing audio", PodcastImportState.PREPARING_AUDIO,
                        track = "audio", trackFraction = ready,
                        downloadedBytes = downloaded, totalBytes = total, speedBytesPerSec = speed,
                    )
                }
                val streaming = if (needsEncode) {
                    StreamingMp3Encode(
                        context = context,
                        output = pendingMp3,
                        title = title,
                        artist = channel,
                        expectedDurationMs = durationMs,
                        sourceFiles = { listOf(partAudioFile, sourceAudioFile) },
                        onEncodedFraction = { encodedFraction = it },
                    ).also { it.start(this) }
                } else {
                    null
                }

                var downloadAttempt = 0
                val maxDownloadAttempts = 3
                var currentStream = stream
                var lastEmit = 0L
                try {
                    while (true) {
                        downloadAttempt++
                        try {
                            downloadYouTubeAudio(
                                jobId = jobId,
                                url = currentStream.url,
                                partFile = partAudioFile,
                                finalFile = sourceAudioFile,
                                userAgent = currentStream.userAgent ?: MobileDownloadUserAgent,
                                httpHeaders = currentStream.httpHeaders,
                                onBytes = { downloaded, total, contiguous ->
                                    streaming?.offer(contiguous)
                                    val now = System.currentTimeMillis()
                                    if (total > 0L) downloadFraction = downloaded.toDouble() / total
                                    if (now - lastEmit >= 250L || downloaded == total) {
                                        lastEmit = now
                                        val elapsed = (now - audioStarted).coerceAtLeast(1L)
                                        emitAudio(downloaded, total, downloaded * 1000L / elapsed)
                                    }
                                },
                                onProgress = onProgress,
                            )
                            break
                        } catch (e: Exception) {
                            if (e is CancellationException) throw e
                            val message = e.message.orEmpty()
                            val refused = message.contains("HTTP 403") || message.contains("HTTP 429") ||
                                message.contains("HTTP 400")
                            if (!refused || downloadAttempt >= maxDownloadAttempts) throw e
                            // YouTube stream URLs expire; resolve again and fetch only
                            // the ranges still missing.
                            log("audio URL refused ($message); resolving again")
                            currentStream = streamResolver.resolve(
                                forceRefresh = true,
                                videoId = videoId,
                                // The same track as the first resolution, never another.
                                preferredAudioTrackId = stream.audioTrackId ?: preferredAudioTrackId,
                                audioTrackHints = inspected?.audioTrackHints.orEmpty(),
                            ).getOrElse { resolveErr ->
                                throw IllegalStateException(
                                    "Audio download failed and re-resolution also failed: " +
                                        (resolveErr.message ?: resolveErr.javaClass.simpleName),
                                )
                            }
                            check(currentStream.audioTrackId == stream.audioTrackId && currentStream.url.isNotEmpty()) {
                                "YouTube no longer offers the selected audio track."
                            }
                            log("audio URL resolved again (length known: ${currentStream.url.contains("clen=")})")
                        }
                    }
                } catch (e: Throwable) {
                    streaming?.abandon()
                    throw e
                }
                val audioDownloadDurationMs = System.currentTimeMillis() - audioStarted
                log("audio download finished in $audioDownloadDurationMs ms (${sourceAudioFile.length()} bytes)")
                streaming?.sourceComplete(sourceAudioFile.length())

                val bitrate = if (streaming != null) {
                    // Report the encode's progress until it catches up.
                    val progressJob = launch {
                        while (true) {
                            delay(250L)
                            emitAudio(sourceAudioFile.length(), sourceAudioFile.length(), 0L)
                        }
                    }
                    val streamed = try {
                        streaming.await()
                    } finally {
                        progressJob.cancel()
                    }
                    val streamedBitrate = if (streamed) {
                        runCatching { verifyMp3(pendingMp3, durationMs) }
                            .onFailure { log("streamed MP3 rejected: ${it.message}") }
                            .getOrNull()
                    } else {
                        null
                    }
                    log("streamed encode ${if (streamedBitrate != null) "finished" else "failed"} at +${System.currentTimeMillis() - audioStarted} ms after audio start")
                    if (streamedBitrate != null) {
                        finishMp3(pendingMp3, finalAudioFile, sourceAudioFile)
                        streamedBitrate
                    } else {
                        encodedFraction = 0.0
                        prepareMp3(sourceAudioFile, finalAudioFile, currentStream.codec, title, channel, durationMs) {
                            encodedFraction = it
                            emitAudio(sourceAudioFile.length(), sourceAudioFile.length(), 0L)
                        }
                    }
                } else {
                    prepareMp3(sourceAudioFile, finalAudioFile, currentStream.codec, title, channel, durationMs) {}
                }
                val audioReadyMs = System.currentTimeMillis() - audioStarted
                log("audio ready in $audioReadyMs ms")
                emit(8, "Verifying files", PodcastImportState.VERIFYING_FILES)
                check(finalAudioFile.isFile && finalAudioFile.length() > 0L) {
                    "Downloaded audio file is invalid or too small."
                }
                val artworkFile = artworkDeferred.await()
                val readyResult = PodcastImportResult(
                    episodeId = "yt_$videoId",
                    podcastId = "yt_channel_${sanitizeFileName(channel).take(40)}",
                    title = title, channelName = channel, description = description,
                    sourceUrl = canonicalUrl, sourceType = "youtube", videoId = videoId,
                    localAudioPath = finalAudioFile.absolutePath, artworkPath = artworkFile?.absolutePath,
                    durationMs = durationMs, publishedAtMs = stream.publishedAtMs ?: System.currentTimeMillis(),
                    audioLanguage = stream.audioLanguageCode, captionLanguage = preferredCaptionLanguage,
                    captionPath = null, captionFormat = null, captionCueCount = 0, captionWarning = null,
                    fileSizeBytes = finalAudioFile.length(), sourceAudioCodec = currentStream.codec,
                    finalMp3Bitrate = bitrate, audioDownloadDurationMs = audioReadyMs,
                    originalAudioLanguage = stream.originalLanguageCode,
                    audioTrackId = stream.youTubeAudioTrackId ?: stream.audioTrackId,
                    audioFormatId = currentStream.formatId,
                    audioTrackKind = stream.audioTrackKind.name.lowercase(),
                    isOriginalAudio = stream.isOriginalAudio,
                    audioSelectionReason = stream.selectionReason,
                    sourceAudioBitrateKbps = currentStream.bitrateKbps,
                    finalAudioCodec = "mp3",
                )
                // Save and start the player without waiting for captions still on the way.
                emit(
                    7, "Saving episode", PodcastImportState.SAVING_EPISODE,
                    track = "audio", trackFraction = 1.0,
                    status = "audio_ready", resultPayload = readyResult.toMap(),
                )
                val (captions, captionError) = captionDeferred.await()

                // The timestamped JSON is the authoritative caption record; the
                // .lrc next to the MP3 is what the player's lyrics engine reads.
                var captionFile: File? = null
                if (captions != null && captions.lrcContent.isNotBlank()) {
                    captionFile = saveCaptions(finalAudioFile, captions)
                }
                emit(7, "Saving episode", PodcastImportState.SAVING_EPISODE)

                val result = readyResult.copy(
                    audioLanguage = stream.audioLanguageCode,
                    captionLanguage = captions?.languageCode ?: preferredCaptionLanguage,
                    captionPath = captionFile?.absolutePath,
                    captionFormat = captions?.format,
                    captionCueCount = captions?.cueCount ?: 0,
                    captionWarning = captionError,
                    captionExtractionDurationMs = captionDurationMs,
                )
                log("ready for offline playback")
                emit(
                    10, "Ready for offline playback", PodcastImportState.READY_FOR_OFFLINE_PLAYBACK,
                    downloadedBytes = finalAudioFile.length(), totalBytes = finalAudioFile.length(),
                    resultPayload = result.toMap(),
                )
                result
            }
        }
    }

    suspend fun importDirectOrRssEpisode(
        jobId: String,
        episodeId: String,
        podcastId: String,
        title: String,
        channelName: String,
        description: String,
        audioUrl: String,
        sourceUrl: String,
        sourceType: String,
        artworkUrl: String?,
        durationMs: Long,
        publishedAtMs: Long,
        transcriptUrl: String?,
        transcriptMimeType: String?,
        transcriptLanguage: String?,
        extractCaptions: Boolean,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ): PodcastImportResult = concurrencySemaphore.withPermit {
        withContext(Dispatchers.IO) {
            ensureMinimumFreeSpace()

            // Stage 1: Check URL
            onProgress(PodcastImportProgressEvent(jobId, 1, "Checking YouTube URL...", fraction = 0.02))

            // Stage 2: Metadata already provided by playlist/feed
            onProgress(PodcastImportProgressEvent(jobId, 2, "Getting Video Information...", fraction = 0.08))

            // Stage 3: Select audio source
            onProgress(PodcastImportProgressEvent(jobId, 3, "Selecting Audio Quality...", fraction = 0.14))

            val ext = resolveAudioExtension(null, audioUrl)
            val safeBase = buildSafeBaseName(title, episodeId.hashCode().toUInt().toString(16))
            val finalAudioFile = File(audioDir, "$safeBase.$ext")
            val partAudioFile = File(tmpDir, "$safeBase.$ext.part")

            coroutineScope {
                val artworkDeferred = async { downloadArtwork(safeBase, artworkUrl) }
                val captionDeferred = async {
                    if (!extractCaptions || transcriptUrl.isNullOrBlank()) {
                        null to null
                    } else {
                        runCatching {
                            captionExtractor.fetchAndConvertTranscriptUrl(
                                transcriptUrl = transcriptUrl,
                                mimeType = transcriptMimeType,
                                languageCode = transcriptLanguage?.ifBlank { "en" } ?: "en",
                            )
                        }.fold(
                            onSuccess = { it to null },
                            onFailure = { null to (it.localizedMessage ?: "Transcript download failed") },
                        )
                    }
                }

                // Stage 4: Download audio
                downloadResumableAudio(
                    jobId = jobId,
                    url = audioUrl,
                    partFile = partAudioFile,
                    finalFile = finalAudioFile,
                    onProgress = { event ->
                        val scaledFraction = 0.18 + (event.fraction * 0.37)
                        onProgress(
                            PodcastImportProgressEvent(
                                jobId = event.jobId,
                                stageIndex = 4,
                                stageName = event.stageName,
                                downloadedBytes = event.downloadedBytes,
                                totalBytes = event.totalBytes,
                                speedBytesPerSec = event.speedBytesPerSec,
                                fraction = scaledFraction.coerceIn(0.0, 1.0),
                                status = event.status,
                                errorMessage = event.errorMessage,
                            ),
                        )
                    },
                )

                // Stage 5: Extract captions
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 5,
                        stageName = "Extracting captions",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.58,
                        status = "running",
                    ),
                )
                if (finalAudioFile.extension.equals("mp3", true)) runCatching { disableCbrSeekTable(finalAudioFile) }
                val (captions, captionError) = captionDeferred.await()

                // Stage 6: Process artwork
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 6,
                        stageName = "Processing artwork",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.72,
                        status = "running",
                    ),
                )
                val artworkFile = artworkDeferred.await()

                var captionFile: File? = null
                if (captions != null && captions.lrcContent.isNotBlank()) {
                    captionFile = saveCaptions(finalAudioFile, captions)
                }

                // Stage 7: Save podcast metadata to database
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 7,
                        stageName = "Saving to Your Podcasts...",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.84,
                        status = "running",
                    ),
                )

                // Stage 8-10: Verify files
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 8,
                        stageName = "Preparing Podcast...",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.90,
                        status = "running",
                    ),
                )

                // Verify audio file is valid and playable
                if (!finalAudioFile.exists() || finalAudioFile.length() <= 64_000L) {
                    throw IllegalStateException("Downloaded audio file is invalid or too small.")
                }

                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 9,
                        stageName = "Ready to Play...",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.95,
                        status = "running",
                    ),
                )

                val result = PodcastImportResult(
                    episodeId = episodeId,
                    podcastId = podcastId,
                    title = title,
                    channelName = channelName,
                    description = description,
                    sourceUrl = sourceUrl,
                    sourceType = sourceType,
                    videoId = null,
                    localAudioPath = finalAudioFile.absolutePath,
                    artworkPath = artworkFile?.absolutePath,
                    durationMs = durationMs,
                    publishedAtMs = publishedAtMs,
                    audioLanguage = null,
                    captionLanguage = captions?.languageCode,
                    captionPath = captionFile?.absolutePath,
                    captionFormat = captions?.format,
                    captionCueCount = captions?.cueCount ?: 0,
                    captionWarning = captionError,
                    fileSizeBytes = finalAudioFile.length(),
                )

                // Stage 10: Complete
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 10,
                        stageName = "Import complete",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 1.0,
                        status = "running",
                        resultPayload = result.toMap(),
                    ),
                )

                result
            }
        }
    }

    suspend fun extractCaptionsForExistingEpisode(
        localAudioPath: String,
        videoId: String?,
        transcriptUrl: String?,
        preferredLanguage: String?,
        preferredTrackId: String? = null,
    ): Map<String, Any?> {
        val request = synchronized(captionRequestLock) {
            (++captionRequestSerial).also { captionRequests[localAudioPath] = it }
        }
        try {
            return withContext(Dispatchers.IO) {
                val audioFile = File(localAudioPath).canonicalFile
                require(audioFile.parentFile == audioDir.canonicalFile) { "Not an imported podcast audio path" }
                val baseName = audioFile.nameWithoutExtension
                if (!videoId.isNullOrBlank() && !baseName.endsWith("_$videoId")) {
                    throw CaptionExtractionException("Requested video does not match this downloaded podcast audio.")
                }
                val extracted = when {
                    !videoId.isNullOrBlank() -> captionExtractor.extractCaptions(videoId, preferredLanguage, preferredTrackId)
                    !transcriptUrl.isNullOrBlank() -> captionExtractor.fetchAndConvertTranscriptUrl(
                        transcriptUrl = transcriptUrl,
                        languageCode = preferredLanguage?.ifBlank { "en" } ?: "en",
                    )
                    else -> null
                } ?: throw CaptionExtractionException("No captions were found for this episode in the requested language.")

                val sidecar = synchronized(captionRequestLock) {
                    if (captionRequests[localAudioPath] != request) {
                        throw CaptionExtractionException("A newer caption selection superseded this request.")
                    }
                    saveCaptions(audioFile, extracted)
                }

                mapOf(
                    "captionPath" to sidecar.absolutePath,
                    "captionLanguage" to extracted.languageCode,
                    "captionFormat" to extracted.format,
                    "cueCount" to extracted.cueCount,
                    "hasWordTimings" to extracted.hasWordTimings,
                    "isAutoGenerated" to extracted.isAutoGenerated,
                )
            }
        } finally {
            synchronized(captionRequestLock) {
                if (captionRequests[localAudioPath] == request) captionRequests.remove(localAudioPath)
            }
        }
    }

    /** Import selected videos from a YouTube playlist as separate podcast episodes. */
    suspend fun importPlaylist(
        playlistInfo: PlaylistInfo,
        selectedVideoIds: List<String>,
        preferredCaptionLanguage: String?,
        extractCaptions: Boolean,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ): PlaylistImportResult = withContext(Dispatchers.IO) {
        ensureMinimumFreeSpace()
        val itemResults = mutableListOf<PlaylistImportItemResult>()
        var completedCount = 0
        var failedCount = 0

        for ((index, videoId) in selectedVideoIds.withIndex()) {
            currentCoroutineContext().ensureActive()

            val itemInfo = playlistInfo.items.firstOrNull { it.videoId == videoId }
            if (itemInfo == null) {
                itemResults += PlaylistImportItemResult(
                    videoId = videoId,
                    title = "",
                    channelName = "",
                    localAudioPath = null,
                    artworkPath = null,
                    captionPath = null,
                    durationMs = 0,
                    status = "skipped",
                    errorMessage = "Item not found in playlist",
                )
                failedCount++
                continue
            }

            val fractionStart = index.toDouble() / selectedVideoIds.size
            val fractionStep = 1.0 / selectedVideoIds.size

            onProgress(
                PodcastImportProgressEvent(
                    jobId = "playlist_${playlistInfo.playlistId}",
                    stageIndex = 1,
                    stageName = "Importing playlist item ${index + 1} of ${selectedVideoIds.size}",
                    downloadedBytes = 0L,
                    totalBytes = 0L,
                    fraction = fractionStart,
                    status = "running",
                ),
            )

            val itemResult = runCatching {
                val canonicalUrl = "https://www.youtube.com/watch?v=$videoId"

                // Stage 1-3: Analyze metadata
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = "playlist_${playlistInfo.playlistId}",
                        stageIndex = 2,
                        stageName = "Extracting metadata: ${itemInfo.title}",
                        downloadedBytes = 0L,
                        totalBytes = 0L,
                        fraction = fractionStart + fractionStep * 0.2,
                        status = "running",
                    ),
                )
                val inspected = runCatching { captionExtractor.inspectVideo(videoId) }.getOrNull()

                // Stage 4: Resolve audio stream
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = "playlist_${playlistInfo.playlistId}",
                        stageIndex = 3,
                        stageName = "Selecting audio source: ${itemInfo.title}",
                        downloadedBytes = 0L,
                        totalBytes = 0L,
                        fraction = fractionStart + fractionStep * 0.4,
                        status = "running",
                    ),
                )
                val stream = streamResolver.resolve(videoId, null, inspected?.audioTrackHints.orEmpty()).getOrElse { error ->
                    val detail = error.message ?: error.javaClass.simpleName
                    throw IllegalStateException("Audio stream resolution failed: $detail")
                }
                if (stream.needsAudioTrackChoice) throw AudioTrackChoiceRequired(stream.availableTracks)

                val title = inspected?.title?.takeIf { it.isNotBlank() } ?: itemInfo.title
                val channel = inspected?.channelName?.takeIf { it.isNotBlank() } ?: itemInfo.channelName
                val description = inspected?.description?.takeIf { it.isNotBlank() } ?: ""
                val durationMs = inspected?.durationMs?.takeIf { it > 0L } ?: stream.durationMs
                val thumbUrl = inspected?.thumbnailUrl ?: itemInfo.thumbnailUrl

                val ext = resolveAudioExtension(stream.mimeType, null)
                val safeBase = buildSafeBaseName(title, videoId)
                val finalAudioFile = File(audioDir, "$safeBase.$ext")
                val partAudioFile = File(tmpDir, "$safeBase.$ext.part")

                // Skip if already imported (duplicate check by file)
                if (finalAudioFile.exists() && finalAudioFile.length() > 64_000L) {
                    completedCount++
                    PlaylistImportItemResult(
                        videoId = videoId,
                        title = title,
                        channelName = channel,
                        localAudioPath = finalAudioFile.absolutePath,
                        artworkPath = null,
                        captionPath = null,
                        durationMs = durationMs,
                        status = "completed",
                        errorMessage = null,
                    )
                } else {
                    // Stage 5: Download audio
                    onProgress(
                        PodcastImportProgressEvent(
                            jobId = "playlist_${playlistInfo.playlistId}",
                            stageIndex = 4,
                            stageName = "Downloading audio: ${itemInfo.title}",
                            downloadedBytes = 0L,
                            totalBytes = 0L,
                            fraction = fractionStart + fractionStep * 0.6,
                            status = "running",
                        ),
                    )
                    downloadChunkedStream(
                        jobId = "playlist_${playlistInfo.playlistId}",
                        url = stream.url,
                        partFile = partAudioFile,
                        finalFile = finalAudioFile,
                        userAgent = stream.userAgent ?: MobileDownloadUserAgent,
                        httpHeaders = stream.httpHeaders,
                        useRange = false,
                        onProgress = { event ->
                            // Scale progress within this item's fraction band
                            val itemFraction = fractionStart + fractionStep * 0.6 + (event.fraction * fractionStep * 0.25)
                            onProgress(
                                PodcastImportProgressEvent(
                                    jobId = event.jobId,
                                    stageIndex = event.stageIndex,
                                    stageName = event.stageName,
                                    downloadedBytes = event.downloadedBytes,
                                    totalBytes = event.totalBytes,
                                    speedBytesPerSec = event.speedBytesPerSec,
                                    fraction = itemFraction.coerceIn(0.0, 1.0),
                                    status = event.status,
                                    errorMessage = event.errorMessage,
                                ),
                            )
                        },
                    )

                    // Stage 6: Extract captions (independent - failure doesn't block audio)
                    onProgress(
                        PodcastImportProgressEvent(
                            jobId = "playlist_${playlistInfo.playlistId}",
                            stageIndex = 5,
                            stageName = "Extracting captions: ${itemInfo.title}",
                            downloadedBytes = finalAudioFile.length(),
                            totalBytes = finalAudioFile.length(),
                            fraction = fractionStart + fractionStep * 0.85,
                            status = "running",
                        ),
                    )
                    var captionPath: String? = null
                    var captionLanguage: String? = null
                    var captionFormat: String? = null
                    var captionCueCount = 0
                    var captionWarning: String? = null

                    if (extractCaptions) {
                        val captionResult = runCatching {
                            captionExtractor.extractCaptions(videoId, preferredCaptionLanguage)
                        }
                        captionResult.fold(
                            onSuccess = { captions ->
                                if (captions?.lrcContent?.isNotBlank() == true) {
                                    captionPath = saveCaptions(finalAudioFile, captions).absolutePath
                                    captionLanguage = captions.languageCode
                                    captionFormat = captions.format
                                    captionCueCount = captions.cueCount
                                }
                            },
                            onFailure = { error ->
                                captionWarning = error.localizedMessage ?: "Caption extraction failed"
                                // Audio is preserved - caption failure is non-fatal
                            },
                        )
                    }

                    // Stage 7: Process artwork
                    onProgress(
                        PodcastImportProgressEvent(
                            jobId = "playlist_${playlistInfo.playlistId}",
                            stageIndex = 6,
                            stageName = "Processing artwork: ${itemInfo.title}",
                            downloadedBytes = finalAudioFile.length(),
                            totalBytes = finalAudioFile.length(),
                            fraction = fractionStart + fractionStep * 0.9,
                            status = "running",
                        ),
                    )
                    val artworkFile = downloadArtwork(safeBase, thumbUrl)

                    // Stage 8-10: Verify and save
                    onProgress(
                        PodcastImportProgressEvent(
                            jobId = "playlist_${playlistInfo.playlistId}",
                            stageIndex = 7,
                            stageName = "Verifying files: ${itemInfo.title}",
                            downloadedBytes = finalAudioFile.length(),
                            totalBytes = finalAudioFile.length(),
                            fraction = fractionStart + fractionStep * 0.95,
                            status = "running",
                        ),
                    )

                    // Verify audio file is valid and playable
                    if (!finalAudioFile.exists() || finalAudioFile.length() <= 64_000L) {
                        throw IllegalStateException("Downloaded audio file is invalid or too small.")
                    }

                    completedCount++
                    PlaylistImportItemResult(
                        videoId = videoId,
                        title = title,
                        channelName = channel,
                        localAudioPath = finalAudioFile.absolutePath,
                        artworkPath = artworkFile?.absolutePath,
                        captionPath = captionPath,
                        durationMs = durationMs,
                        status = "completed",
                        errorMessage = captionWarning,
                    )
                }
            }.fold(
                onSuccess = { it },
                onFailure = { error ->
                    failedCount++
                    PlaylistImportItemResult(
                        videoId = videoId,
                        title = itemInfo.title,
                        channelName = itemInfo.channelName,
                        localAudioPath = null,
                        artworkPath = null,
                        captionPath = null,
                        durationMs = itemInfo.durationMs,
                        status = "failed",
                        errorMessage = error.message ?: error::class.simpleName,
                    )
                },
            )

            itemResults += itemResult
        }

        PlaylistImportResult(
            playlistId = playlistInfo.playlistId,
            playlistTitle = playlistInfo.playlistTitle,
            totalItems = selectedVideoIds.size,
            completedItems = completedCount,
            failedItems = failedCount,
            itemResults = itemResults.toList(),
        )
    }

    fun deleteEpisodeFiles(localAudioPath: String?, artworkPath: String?, captionPath: String?) {
        listOfNotNull(localAudioPath, artworkPath, captionPath).forEach { path ->
            runCatching {
                val f = File(path)
                // Safety: only delete files inside our dedicated muses_podcasts directory!
                if (f.canonicalPath.startsWith(rootDir.canonicalPath + File.separator) && f.exists()) {
                    f.delete()
                }
            }
        }
        if (!localAudioPath.isNullOrBlank()) {
            runCatching {
                val ownedAudio = File(localAudioPath).canonicalFile
                if (ownedAudio.parentFile != audioDir.canonicalFile) return@runCatching
                val base = ownedAudio.nameWithoutExtension
                File(audioDir, "$base.lrc").takeIf { it.exists() }?.delete()
                // Identity and the track-specific copies share the episode's base name.
                captionsDir.listFiles { file -> file.name.startsWith("$base.") }?.forEach { it.delete() }
                for (suffix in listOf("source", "crop.json", "jpg", "square-v2.jpg")) {
                    File(artworkDir, "$base.$suffix").takeIf { it.isFile }?.delete()
                }
            }
        }
    }

    fun cleanTempFiles() {
        tmpDir.listFiles()?.forEach { file ->
            runCatching { file.delete() }
        }
    }

    /** Uses the byte-range query used by the supplied youtube-dl YouTube extractor.
     * Small bounded requests avoid YouTube's long-response throttling. Each chunk is
     * verified before appending; a server ignoring ranges cannot corrupt the file.
     */
    private suspend fun downloadYouTubeAudio(
        jobId: String, url: String, partFile: File, finalFile: File,
        userAgent: String, httpHeaders: Map<String, String>,
        onBytes: (downloaded: Long, total: Long, contiguous: Long) -> Unit,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ) {
        val parsed = url.toHttpUrlOrNull() ?: error("Invalid audio stream URL")
        val total = parsed.queryParameter("clen")?.toLongOrNull()
        if (total == null || total <= 0L) {
            // Without a length the stream comes in one request, so nothing is
            // whole until it ends.
            downloadChunkedStream(jobId, url, partFile, finalFile, userAgent, httpHeaders, false, onProgress)
            val length = finalFile.length()
            onBytes(length, length, length)
            return
        }
        check(StatFs(rootDir.absolutePath).availableBytes > total + 160L * 1024L * 1024L) {
            "Insufficient storage for the source audio and MP3. Free some space and retry."
        }
        if (finalFile.isFile && finalFile.length() == total) {
            onBytes(total, total, total)
            return
        }
        rangeDownload.download(parsed, total, partFile, finalFile, userAgent, httpHeaders) { downloaded, contiguous ->
            onBytes(downloaded, total, contiguous)
        }
    }

    /**
     * Downloads audio from a URL. For YouTube streaming URLs, Range requests are
     * skipped entirely because YouTube frequently ignores them (returns 200
     * instead of 206) which would corrupt the partial write. Instead a single
     * sequential GET is used.
     *
     * Port of Podcasty's `YouTubeMusicDownloadManager.downloadStreamChunked` (yt-dlp HttpFD).
     */
    private suspend fun downloadChunkedStream(
        jobId: String,
        url: String,
        partFile: File,
        finalFile: File,
        userAgent: String,
        httpHeaders: Map<String, String>,
        useRange: Boolean,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ) {
        if (finalFile.exists() && finalFile.length() > 64_000L) {
            onProgress(
                PodcastImportProgressEvent(
                    jobId = jobId,
                    stageIndex = 4,
                    stageName = "Downloading audio",
                    downloadedBytes = finalFile.length(),
                    totalBytes = finalFile.length(),
                    fraction = 0.85,
                ),
            )
            return
        }
        if (partFile.exists()) partFile.delete()

        var downloadedBytes = 0L
        var totalContentLength = -1L
        val baseChunkSize = 9_500_000L
        val startedAtMs = System.currentTimeMillis()
        var lastEmitMs = 0L

        try {
            RandomAccessFile(partFile, "rw").use { raf ->
                var retries = 0
                while (true) {
                    currentCoroutineContext().ensureActive()
                    if (totalContentLength in 1..downloadedBytes) break
                    if (!useRange && downloadedBytes > 0L) {
                        downloadedBytes = 0L
                        raf.setLength(0L)
                    }

                    val requestBuilder = Request.Builder()
                        .url(url)
                        .get()
                        .header("Accept-Encoding", "identity")
                        .header("User-Agent", userAgent)
                    for ((key, value) in httpHeaders) {
                        if (key.lowercase() != "user-agent") {
                            requestBuilder.header(key, value)
                        }
                    }
                    if (useRange && totalContentLength > 0L) {
                        val rangeStart = downloadedBytes
                        val chunkSpan = Random.nextLong((baseChunkSize * 95) / 100, baseChunkSize + 1)
                        val rangeEnd = minOf(rangeStart + chunkSpan - 1L, totalContentLength - 1L)
                        requestBuilder.header("Range", "bytes=$rangeStart-$rangeEnd")
                    }

                    val chunkResult = runCatching {
                        httpClient.newCall(requestBuilder.build()).execute().use { response ->
                            val code = response.code
                            if (code == 416) return@use -1L
                            if (!response.isSuccessful && code != 206) {
                                throw IllegalStateException("Audio download failed (HTTP $code)")
                            }
                            // Validate content type: reject HTML error pages
                            val contentType = response.header("Content-Type")?.lowercase() ?: ""
                            if (contentType.contains("text/html") && !contentType.contains("audio")) {
                                throw IllegalStateException("Server returned HTML instead of audio (possible YouTube block)")
                            }
                            if (totalContentLength <= 0L) {
                                val cr = response.header("Content-Range")
                                totalContentLength = cr?.substringAfter('/', "")?.toLongOrNull()
                                    ?: response.header("Content-Length")?.toLongOrNull()
                                    ?: -1L
                            }
                            val body = response.body ?: throw IllegalStateException("Empty audio response")
                            val buffer = ByteArray(32 * 1024)
                            var chunkRead = 0L
                            // When not using Range, body starts from byte 0; seek only on first chunk
                            val writeOffset = if (useRange) downloadedBytes else 0L
                            raf.seek(writeOffset)
                            body.byteStream().use { input ->
                                while (true) {
                                    currentCoroutineContext().ensureActive()
                                    val read = input.read(buffer)
                                    if (read <= 0) break
                                    raf.write(buffer, 0, read)
                                    downloadedBytes += read
                                    chunkRead += read
                                    val now = System.currentTimeMillis()
                                    if (now - lastEmitMs >= 200L) {
                                        lastEmitMs = now
                                        val elapsedSec = ((now - startedAtMs).coerceAtLeast(1L)) / 1000.0
                                        val speed = (downloadedBytes / elapsedSec).toLong()
                                        val frac = if (totalContentLength > 0L) {
                                            0.18 + 0.67 * (downloadedBytes.toDouble() / totalContentLength.toDouble()).coerceIn(0.0, 1.0)
                                        } else {
                                            0.45
                                        }
                                        onProgress(
                                            PodcastImportProgressEvent(
                                                jobId = jobId,
                                                stageIndex = 4,
                                                stageName = "Downloading audio",
                                                downloadedBytes = downloadedBytes,
                                                totalBytes = totalContentLength.coerceAtLeast(0L),
                                                speedBytesPerSec = speed,
                                                fraction = frac,
                                            ),
                                        )
                                    }
                                }
                            }
                            if (response.code == 200 && totalContentLength <= 0L) {
                                totalContentLength = downloadedBytes
                            }
                            chunkRead
                        }
                    }

                    val readCount = chunkResult.getOrElse { err ->
                        if (err is CancellationException) throw err
                        retries++
                        if (retries > 3) throw err
                        delay(700L * retries)
                        continue
                    }
                    retries = 0
                    if (readCount <= 0L) break
                    if (!useRange) break // Single GET completed
                }
            }

            if (!partFile.exists() || partFile.length() <= 0L) {
                throw IllegalStateException("Downloaded audio file was empty.")
            }
            if (totalContentLength > 0L && partFile.length() != totalContentLength) {
                throw IllegalStateException(
                    "Audio download was incomplete (${partFile.length()} of $totalContentLength bytes)."
                )
            }
            // Verify downloaded content is not an HTML error page
            verifyAudioFile(partFile)
            if (finalFile.exists()) finalFile.delete()
            if (!partFile.renameTo(finalFile)) {
                partFile.copyTo(finalFile, overwrite = true)
                partFile.delete()
            }
        } catch (t: Throwable) {
            runCatching { partFile.delete() }
            throw t
        }
    }

    /// Verifies the downloaded file starts with audio data, not HTML.
    private fun verifyAudioFile(file: File) {
        file.inputStream().use { input ->
            val buffer = ByteArray(16)
            val read = input.read(buffer)
            if (read > 0) {
                val header = String(buffer, 0, read, charset = java.nio.charset.StandardCharsets.US_ASCII).lowercase()
                if (header.contains("<html") || header.contains("<!doctype") || header.contains("<head>")) {
                    throw IllegalStateException("Downloaded file appears to be an HTML error page, not audio.")
                }
            }
        }
    }

    /**
     * Port of Podcasty's `PodcastAudioDownloader` resumable HTTP Range downloader.
     */
    private suspend fun downloadResumableAudio(
        jobId: String,
        url: String,
        partFile: File,
        finalFile: File,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ) {
        if (finalFile.isFile && finalFile.length() > 16_384L) {
            onProgress(
                PodcastImportProgressEvent(
                    jobId = jobId,
                    stageIndex = 4,
                    stageName = "Downloading audio",
                    downloadedBytes = finalFile.length(),
                    totalBytes = finalFile.length(),
                    fraction = 0.85,
                ),
            )
            return
        }

        val existingBytes = if (partFile.isFile) partFile.length() else 0L
        val reqBuilder = Request.Builder()
            .url(url)
            .get()
            .header("Accept-Encoding", "identity")
            .header("User-Agent", "Muses/1.0 (Android; PodcastyEngine)")
        if (existingBytes > 0L) {
            reqBuilder.header("Range", "bytes=$existingBytes-")
        }

        val startedAtMs = System.currentTimeMillis()
        var lastEmitMs = 0L

        try {
            httpClient.newCall(reqBuilder.build()).execute().use { response ->
                if (!response.isSuccessful && response.code != 206) {
                    throw IllegalStateException("Audio download failed (HTTP ${response.code})")
                }
                val isResumed = response.code == 206 && existingBytes > 0L
                val startOffset = if (isResumed) existingBytes else 0L
                if (!isResumed && partFile.exists()) partFile.delete()

                val expectedLen = response.header("Content-Length")?.toLongOrNull() ?: -1L
                val totalBytes = if (expectedLen > 0L) startOffset + expectedLen else -1L
                val body = response.body ?: throw IllegalStateException("Empty audio response body")

                var writtenSession = 0L
                RandomAccessFile(partFile, "rw").use { raf ->
                    raf.seek(startOffset)
                    val buffer = ByteArray(32 * 1024)
                    body.byteStream().use { input ->
                        while (true) {
                            currentCoroutineContext().ensureActive()
                            val read = input.read(buffer)
                            if (read <= 0) break
                            raf.write(buffer, 0, read)
                            writtenSession += read
                            val downloaded = startOffset + writtenSession
                            val now = System.currentTimeMillis()
                            if (now - lastEmitMs >= 200L) {
                                lastEmitMs = now
                                val elapsedSec = ((now - startedAtMs).coerceAtLeast(1L)) / 1000.0
                                val speed = (writtenSession / elapsedSec).toLong()
                                val frac = if (totalBytes > 0L) {
                                    0.18 + 0.67 * (downloaded.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0)
                                } else {
                                    0.45
                                }
                                onProgress(
                                    PodcastImportProgressEvent(
                                        jobId = jobId,
                                        stageIndex = 4,
                                        stageName = "Downloading audio",
                                        downloadedBytes = downloaded,
                                        totalBytes = totalBytes.coerceAtLeast(0L),
                                        speedBytesPerSec = speed,
                                        fraction = frac,
                                    ),
                                )
                            }
                        }
                    }
                }
                if (expectedLen > 0L && writtenSession < expectedLen) {
                    throw IllegalStateException("Incomplete audio download ($writtenSession / $expectedLen bytes)")
                }
            }

            if (!partFile.isFile || partFile.length() <= 0L) {
                throw IllegalStateException("Downloaded audio file was empty.")
            }
            if (finalFile.exists()) finalFile.delete()
            if (!partFile.renameTo(finalFile)) {
                partFile.copyTo(finalFile, overwrite = true)
                partFile.delete()
            }
        } catch (ce: CancellationException) {
            runCatching { partFile.delete() }
            throw ce
        }
    }

    /// Encodes [source] to MP3 at [target] after it has downloaded; an MP3
    /// source is kept as it is. [onEncodedFraction] gets FFmpeg's measured
    /// position in the audio.
    private suspend fun prepareMp3(
        source: File,
        target: File,
        codec: String,
        title: String,
        artist: String,
        expectedDurationMs: Long = 0L,
        onEncodedFraction: (Double) -> Unit,
    ): Int {
        val pending = File(tmpDir, "${target.name}.encoding.mp3")
        if (codec.equals("mp3", ignoreCase = true)) {
            source.copyTo(pending, overwrite = true)
        } else {
            suspendCancellableCoroutine<Unit> { continuation ->
                val session = FFmpegKit.executeWithArgumentsAsync(
                    mp3EncodeArguments(source.absolutePath, pending, title, artist),
                    { finished ->
                        if (continuation.isActive) {
                            if (ReturnCode.isSuccess(finished.returnCode)) continuation.resume(Unit)
                            else continuation.resumeWithException(IllegalStateException("MP3 conversion failed. Retry the import."))
                        }
                    },
                    null,
                    { statistics ->
                        if (expectedDurationMs > 0L) {
                            onEncodedFraction((statistics.time / expectedDurationMs).coerceIn(0.0, 1.0))
                        }
                    },
                )
                continuation.invokeOnCancellation { FFmpegKit.cancel(session.sessionId) }
            }
        }
        currentCoroutineContext().ensureActive()
        val bitrate = verifyMp3(pending, 0L)
        finishMp3(pending, target, source)
        return bitrate
    }

    /// Checks that [mp3] is an MP3 the player can read, and, given the
    /// source's length, that none of it is missing. Returns its bitrate.
    private fun verifyMp3(mp3: File, expectedDurationMs: Long): Int {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(mp3.absolutePath)
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            check(duration > 0L && retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) == "audio/mpeg") {
                "The MP3 could not be verified for playback."
            }
            check(expectedDurationMs <= 0L || duration >= expectedDurationMs - maxOf(2_000L, expectedDurationMs / 100L)) {
                "The MP3 is shorter than the source (${duration} of ${expectedDurationMs} ms)."
            }
            return retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull() ?: 0
        } finally {
            retriever.release()
        }
    }

    private fun finishMp3(pending: File, target: File, source: File) {
        disableCbrSeekTable(pending)
        check(pending.renameTo(target)) { "Unable to save MP3. Check available storage." }
        source.delete()
    }

    private val artworkProcessingLock = Any()

    private fun downloadArtwork(baseName: String, artworkUrl: String?): File? {
        val cached = File(artworkDir, "$baseName.square-v2.jpg")
        if (cached.isFile && cached.length() > 0L) return cached
        val url = artworkUrl?.trim()?.takeIf { it.startsWith("http://") || it.startsWith("https://") } ?: return null
        return runCatching {
            val req = Request.Builder().url(url).get()
                .header("User-Agent", "Muses/1.0 (Android; PodcastyEngine)").build()
            httpClient.newCall(req).execute().use { response ->
                if (!response.isSuccessful) return@use null
                val body = response.body ?: return@use null
                val limit = 10 * 1024 * 1024
                if (body.contentLength() > limit) return@use null
                val bytes = ByteArrayOutputStream().use { output ->
                    body.byteStream().use { input ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            check(output.size() + count <= limit) { "Artwork exceeds 10 MB" }
                            output.write(buffer, 0, count)
                        }
                    }
                    output.toByteArray()
                }
                writeSquareArtwork(baseName, bytes)
            }
        }.getOrNull()
    }

    /** The episode's validated caption JSON, or its LRC when no JSON exists. */
    fun readCaptionDocument(localAudioPath: String): Map<String, Any?>? = synchronized(captionFilesLock) {
        val audio = File(localAudioPath).canonicalFile
        require(audio.parentFile == audioDir.canonicalFile) { "Not an imported podcast audio path" }
        val base = audio.nameWithoutExtension
        val json = File(captionsDir, "$base.json")
        val lrc = File(audioDir, "$base.lrc")
        val document = if (json.isFile) json else lrc.takeIf { it.isFile } ?: return@synchronized null
        require(document.length() <= 8 * 1024 * 1024) { "Caption document exceeds 8 MB" }
        val text = document.readText(Charsets.UTF_8)
        if (document == json) {
            val identity = JSONObject(text).optJSONObject("identity")
            if (identity != null) {
                require(base.endsWith("_${identity.optString("videoId")}")) { "Caption video does not match the audio file" }
                val original = File(captionsDir, "$base.source")
                require(original.isFile && original.length() <= 8 * 1024 * 1024) { "Original caption source is missing" }
                val digest = java.security.MessageDigest.getInstance("SHA-256")
                    .digest(original.readBytes()).joinToString("") { "%02x".format(it) }
                require(digest == identity.optString("sourceSha256")) { "Caption source identity failed validation. Retry captions." }
            }
        }
        mapOf("format" to if (document == json) "json" else "lrc",
            "text" to text, "path" to document.absolutePath)
    }

    /** Reprocesses only this engine's own artwork. Originals and old cache
     * paths remain intact; callers publish the new versioned URI in their DB.
     */
    fun prepareEpisodeArtwork(localPath: String): String? {
        val old = File(localPath).canonicalFile
        if (old.parentFile != artworkDir.canonicalFile || !old.isFile || old.length() > 10 * 1024 * 1024) return null
        if (old.name.endsWith(".square-v2.jpg")) return old.absolutePath
        val base = old.nameWithoutExtension
        val original = File(artworkDir, "$base.source").takeIf { it.isFile } ?: old
        return writeSquareArtwork(base, original.readBytes())?.absolutePath
    }

    private fun writeSquareArtwork(baseName: String, bytes: ByteArray): File? = synchronized(artworkProcessingLock) {
        val target = File(artworkDir, "$baseName.square-v2.jpg")
        if (target.isFile && target.length() > 0L) return@synchronized target
        if (bytes.isEmpty()) return@synchronized null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@synchronized null
        val shortest = minOf(bounds.outWidth, bounds.outHeight)
        var sample = 1
        while (shortest / (sample * 2) >= 1024 || maxOf(bounds.outWidth, bounds.outHeight) / sample > 4096) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size,
            BitmapFactory.Options().apply { inSampleSize = sample }) ?: return@synchronized null
        try {
            val original = File(artworkDir, "$baseName.source")
            if (!original.exists()) {
                val pendingOriginal = File(artworkDir, "$baseName.source.pending")
                try {
                    pendingOriginal.writeBytes(bytes)
                    check(pendingOriginal.renameTo(original)) { "Unable to preserve original podcast artwork" }
                } finally { pendingOriginal.delete() }
            }
            val crop = PodcastArtworkCrop.square(decoded.width, decoded.height, decoded::getPixel)
            val square = Bitmap.createBitmap(decoded, crop.left, crop.top, crop.side, crop.side)
            val pending = File(artworkDir, "$baseName.square-v2.pending")
            try {
                pending.outputStream().buffered().use { output ->
                    check(square.compress(Bitmap.CompressFormat.JPEG, 95, output))
                }
                check(pending.renameTo(target)) { "Unable to publish podcast artwork" }
                File(artworkDir, "$baseName.crop.json").writeText(JSONObject().apply {
                    put("version", 2)
                    put("sourceWidth", bounds.outWidth); put("sourceHeight", bounds.outHeight)
                    put("decodedWidth", decoded.width); put("decodedHeight", decoded.height)
                    put("left", crop.left); put("top", crop.top); put("side", crop.side)
                }.toString())
                target
            } finally {
                pending.delete()
                if (square !== decoded) square.recycle()
            }
        } finally {
            decoded.recycle()
        }
    }

    private fun ensureMinimumFreeSpace() {
        val stat = StatFs(rootDir.absolutePath)
        val availBytes = stat.availableBytes
        if (availBytes < 50L * 1024L * 1024L) {
            throw IllegalStateException("Insufficient storage space (at least 50 MB free required).")
        }
    }

    /**
     * Writes every caption file of one episode together, so a reader never
     * pairs a new transcript with an old source. The timestamped JSON is the
     * authoritative record; the returned .lrc next to the audio is what the
     * lock screen and the caption sheet read.
     */
    private fun saveCaptions(audioFile: File, captions: ExtractedCaptionsResult): File = synchronized(captionFilesLock) {
        val base = audioFile.nameWithoutExtension
        fun write(suffix: String, text: String?) {
            val file = File(captionsDir, "$base.$suffix")
            // A part this transcript lacks must not survive from an earlier one.
            if (text == null) file.delete() else file.writeText(text, Charsets.UTF_8)
        }
        preserveCaptionVersion(base, captions)
        write("source", captions.rawCaptionSource)
        write("json", captions.timestampedJson)
        write("identity.json", captions.identityJson)
        write("lrc", captions.lrcContent)
        File(audioDir, "$base.lrc").apply { writeText(captions.lrcContent, Charsets.UTF_8) }
    }

    /** Immutable track-specific originals; canonical sidecars are validated aliases. */
    private fun preserveCaptionVersion(base: String, captions: ExtractedCaptionsResult) {
        val identity = captions.identityJson?.let(::JSONObject) ?: return
        val key = identity.optString("cacheKey")
        require(key.matches(Regex("[a-f0-9]{64}"))) { "Invalid caption cache identity" }
        val prefix = "$base.$key"
        captions.rawCaptionSource?.let { File(captionsDir, "$prefix.source").writeText(it, Charsets.UTF_8) }
        captions.timestampedJson?.let { File(captionsDir, "$prefix.json").writeText(it, Charsets.UTF_8) }
    }

    private fun buildSafeBaseName(title: String, uniqueSuffix: String): String {
        val cleanTitle = sanitizeFileName(title).take(48).trimEnd('_')
        val cleanSuffix = sanitizeFileName(uniqueSuffix).take(24)
        return if (cleanTitle.isNotBlank()) "${cleanTitle}_$cleanSuffix" else "podcast_$cleanSuffix"
    }

    private fun sanitizeFileName(raw: String): String =
        raw.replace(Regex("[^A-Za-z0-9._-]+"), "_").trim('_')

    private fun resolveAudioExtension(mimeType: String?, url: String?): String {
        val mime = mimeType?.lowercase(Locale.US).orEmpty()
        when {
            mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") -> return "m4a"
            mime.contains("webm") -> return "webm"
            mime.contains("opus") -> return "opus"
            mime.contains("ogg") -> return "ogg"
            mime.contains("mpeg") || mime.contains("mp3") -> return "mp3"
            mime.contains("flac") -> return "flac"
            mime.contains("wav") -> return "wav"
        }
        val cleanUrl = url.orEmpty().substringBefore('?').substringBefore('#')
        val fromUrl = cleanUrl.substringAfterLast('.', "").lowercase(Locale.US)
        return if (fromUrl in setOf("mp3", "m4a", "aac", "ogg", "opus", "flac", "wav", "m4b")) fromUrl else "m4a"
    }

    companion object {
        private const val MobileDownloadUserAgent =
            "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
    }
}
