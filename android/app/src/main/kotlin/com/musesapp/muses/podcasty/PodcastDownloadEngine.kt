/*
 * Muses — Integrated Podcasty Podcast Download & Caption Orchestration Engine
 * Reused from Podcasty's YouTubeMusicDownloadManager (yt-dlp HttpFD chunked Range downloader)
 * and PodcastAudioDownloader (resumable HTTP Range downloader), GNU GPL v3.0.
 */
package com.musesapp.muses.podcasty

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
)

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

    private val rootDir: File by lazy {
        File(context.filesDir, "muses_podcasts").apply { mkdirs() }
    }
    private val audioDir: File by lazy { File(rootDir, "audio").apply { mkdirs() } }
    private val artworkDir: File by lazy { File(rootDir, "artwork").apply { mkdirs() } }
    private val captionsDir: File by lazy { File(rootDir, "captions").apply { mkdirs() } }
    private val tmpDir: File by lazy { File(rootDir, "tmp").apply { mkdirs() } }

    suspend fun importYouTube(
        jobId: String,
        urlOrVideoId: String,
        preferredAudioTrackId: String?,
        preferredCaptionLanguage: String?,
        extractCaptions: Boolean,
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ): PodcastImportResult = concurrencySemaphore.withPermit {
        withContext(Dispatchers.IO) {
            ensureMinimumFreeSpace()
            val videoId = YouTubeUrlParser.extractVideoId(urlOrVideoId)
            val canonicalUrl = "https://www.youtube.com/watch?v=$videoId"

            // Stage 1: Check URL
            onProgress(PodcastImportProgressEvent(jobId, 1, "Checking YouTube URL...", fraction = 0.02))

            // Stage 2: Extract metadata
            onProgress(PodcastImportProgressEvent(jobId, 2, "Getting Video Information...", fraction = 0.08))
            val inspected = runCatching { captionExtractor.inspectVideo(videoId) }.getOrNull()

            // Stage 3: Select audio source
            onProgress(PodcastImportProgressEvent(jobId, 3, "Selecting Audio Quality...", fraction = 0.14))

            coroutineScope {
                var captionDurationMs = 0L
                val streamResult = async {
                    streamResolver.resolve(
                        videoId = videoId,
                        preferredAudioTrackId = preferredAudioTrackId,
                        audioTrackHints = inspected?.audioTrackHints.orEmpty(),
                    )
                }
                val captionDeferred = async {
                    if (!extractCaptions) {
                        null to null
                    } else {
                        val captionStarted = System.currentTimeMillis()
                        android.util.Log.i("MusesPodcastImport", "$jobId captions started at $captionStarted")
                        runCatching {
                            captionExtractor.extractCaptions(videoId, preferredCaptionLanguage)
                        }.also {
                            captionDurationMs = System.currentTimeMillis() - captionStarted
                            android.util.Log.i("MusesPodcastImport", "$jobId captions finished in $captionDurationMs ms")
                        }.fold(
                            onSuccess = { it to if (it == null) "Captions were empty. Retry captions from the episode menu." else null },
                            onFailure = {
                                if (it is CancellationException) throw it
                                null to "Captions could not be downloaded. Retry captions from the episode menu."
                            },
                        )
                    }
                }

                val stream = streamResult.await().getOrElse { error ->
                    val detail = error.message ?: error.javaClass.simpleName
                    throw IllegalStateException("Audio stream resolution failed: $detail")
                }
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
                    downloadArtwork(safeBase, thumbUrl)
                }

                // Stage 4: Download audio with URL re-resolution retry
                // YouTube streaming URLs expire quickly; on 403/429/connection
                // failure we re-resolve the URL and retry.
                val audioStarted = System.currentTimeMillis()
                android.util.Log.i("MusesPodcastImport", "$jobId audio started at $audioStarted")
                var downloadError: Throwable? = null
                var downloadAttempt = 0
                val maxDownloadAttempts = 3
                var currentStream = stream

                while (downloadAttempt < maxDownloadAttempts) {
                    downloadAttempt++
                    onProgress(
                        PodcastImportProgressEvent(
                            jobId = jobId,
                            stageIndex = 4,
                            stageName = "Downloading audio (attempt $downloadAttempt/$maxDownloadAttempts)",
                            downloadedBytes = 0L,
                            totalBytes = 0L,
                            fraction = 0.18 + (0.37 * (downloadAttempt - 1).toDouble() / maxDownloadAttempts),
                            status = "running",
                        ),
                    )
                    try {
                        downloadYouTubeAudio(
                            jobId = jobId,
                            url = currentStream.url,
                            partFile = partAudioFile,
                            finalFile = sourceAudioFile,
                            userAgent = currentStream.userAgent ?: MobileDownloadUserAgent,
                            httpHeaders = currentStream.httpHeaders,
                            onProgress = { event ->
                                // Scale progress within stage 4 (0.18 to 0.55)
                                val attemptOffset = 0.18 + (0.37 * (downloadAttempt - 1).toDouble() / maxDownloadAttempts)
                                val attemptSpan = 0.37 / maxDownloadAttempts
                                val scaledFraction = attemptOffset + (event.fraction * attemptSpan)
                                onProgress(
                                    PodcastImportProgressEvent(
                                        jobId = event.jobId,
                                        stageIndex = 4,
                                        stageName = "Downloading MP3...",
                                        downloadedBytes = event.downloadedBytes,
                                        totalBytes = event.totalBytes,
                                        speedBytesPerSec = event.speedBytesPerSec,
                                        fraction = event.fraction,
                                        status = event.status,
                                        errorMessage = event.errorMessage,
                                    ),
                                )
                            },
                        )
                        // Download succeeded
                        downloadError = null
                        break
                    } catch (e: Exception) {
                        if (e is CancellationException) throw e
                        downloadError = e
                        val code = when (e) {
                            is IllegalStateException -> e.message?.let { m ->
                                when {
                                    m.contains("HTTP 403") -> 403
                                    m.contains("HTTP 429") -> 429
                                    m.contains("HTTP 400") -> 400
                                    else -> -1
                                }
                            } else -> -1
                        }
                        if (code == 403 || code == 429 || code == 400) {
                            // YouTube URL expired or blocked; re-resolve and retry
                            onProgress(
                                PodcastImportProgressEvent(
                                    jobId = jobId,
                                    stageIndex = 3,
                                    stageName = "Re-resolving audio source (attempt $downloadAttempt)",
                                    downloadedBytes = 0L,
                                    totalBytes = 0L,
                                    fraction = 0.14,
                                    status = "running",
                                ),
                            )
                            val retryResult = streamResolver.resolve(
                                forceRefresh = true,
                                videoId = videoId,
                                preferredAudioTrackId = preferredAudioTrackId,
                                audioTrackHints = inspected?.audioTrackHints.orEmpty(),
                            )
                            currentStream = retryResult.getOrElse { resolveErr ->
                                throw IllegalStateException(
                                    "Audio download failed and re-resolution also failed: " +
                                        (resolveErr.message ?: resolveErr.javaClass.simpleName)
                                )
                            }
                            continue
                        }
                        // Non-retryable error
                        throw e
                    }
                }

                if (downloadError != null) {
                    throw downloadError
                }

                val audioDownloadDurationMs = System.currentTimeMillis() - audioStarted
                android.util.Log.i("MusesPodcastImport", "$jobId audio finished in $audioDownloadDurationMs ms")
                onProgress(PodcastImportProgressEvent(jobId, 6, "Preparing Podcast..."))
                val bitrate = prepareMp3(sourceAudioFile, finalAudioFile, currentStream.codec, title, channel)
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
                    finalMp3Bitrate = bitrate, audioDownloadDurationMs = audioDownloadDurationMs,
                )
                // Save and start the existing player without waiting for the caption request.
                onProgress(PodcastImportProgressEvent(jobId, 7, "Saving to Your Podcasts...",
                    status = "audio_ready", resultPayload = readyResult.toMap()))
                onProgress(PodcastImportProgressEvent(jobId, 5, "Downloading Captions..."))
                val (captions, captionError) = captionDeferred.await()

                // Write sidecar .lrc next to audio AND in captions/ so Muses's lyrics engine loads it immediately
                var captionFile: File? = null
                if (captions != null && captions.lrcContent.isNotBlank()) {
                    val sidecar = File(audioDir, "$safeBase.lrc")
                    sidecar.writeText(captions.lrcContent, Charsets.UTF_8)
                    val backup = File(captionsDir, "$safeBase.lrc")
                    backup.writeText(captions.lrcContent, Charsets.UTF_8)
                    captions.timestampedJson?.let { File(captionsDir, "$safeBase.json").writeText(it, Charsets.UTF_8) }
                    captionFile = sidecar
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
                if (!finalAudioFile.exists() || finalAudioFile.length() == 0L) {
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
                    episodeId = "yt_$videoId",
                    podcastId = "yt_channel_${sanitizeFileName(channel).take(40)}",
                    title = title,
                    channelName = channel,
                    description = description,
                    sourceUrl = canonicalUrl,
                    sourceType = "youtube",
                    videoId = videoId,
                    localAudioPath = finalAudioFile.absolutePath,
                    artworkPath = artworkFile?.absolutePath,
                    durationMs = durationMs,
                    publishedAtMs = stream.publishedAtMs ?: System.currentTimeMillis(),
                    audioLanguage = stream.audioLanguageCode ?: stream.audioTrackDisplayName,
                    captionLanguage = captions?.languageCode ?: preferredCaptionLanguage,
                    captionPath = captionFile?.absolutePath,
                    captionFormat = captions?.format,
                    captionCueCount = captions?.cueCount ?: 0,
                    captionWarning = captionError,
                    sourceAudioCodec = currentStream.codec,
                    finalMp3Bitrate = bitrate,
                    audioDownloadDurationMs = audioDownloadDurationMs,
                    captionExtractionDurationMs = captionDurationMs,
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
                    val sidecar = File(audioDir, "$safeBase.lrc")
                    sidecar.writeText(captions.lrcContent, Charsets.UTF_8)
                    val backup = File(captionsDir, "$safeBase.lrc")
                    backup.writeText(captions.lrcContent, Charsets.UTF_8)
                    captionFile = sidecar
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
    ): Map<String, Any?> = withContext(Dispatchers.IO) {
        val audioFile = File(localAudioPath)
        val baseName = audioFile.nameWithoutExtension
        val extracted = when {
            !videoId.isNullOrBlank() -> captionExtractor.extractCaptions(videoId, preferredLanguage)
            !transcriptUrl.isNullOrBlank() -> captionExtractor.fetchAndConvertTranscriptUrl(
                transcriptUrl = transcriptUrl,
                languageCode = preferredLanguage?.ifBlank { "en" } ?: "en",
            )
            else -> null
        } ?: throw CaptionExtractionException("No captions were found for this episode in the requested language.")

        val sidecar = File(audioFile.parentFile ?: audioDir, "$baseName.lrc")
        extracted.timestampedJson?.let { File(captionsDir, "$baseName.json").writeText(it, Charsets.UTF_8) }
        sidecar.writeText(extracted.lrcContent, Charsets.UTF_8)
        File(captionsDir, "$baseName.lrc").writeText(extracted.lrcContent, Charsets.UTF_8)

        mapOf(
            "captionPath" to sidecar.absolutePath,
            "captionLanguage" to extracted.languageCode,
            "captionFormat" to extracted.format,
            "cueCount" to extracted.cueCount,
            "hasWordTimings" to extracted.hasWordTimings,
            "isAutoGenerated" to extracted.isAutoGenerated,
        )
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
                    var captionFile: File? = null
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
                                    val sidecar = File(audioDir, "$safeBase.lrc")
                                    sidecar.writeText(captions!!.lrcContent, Charsets.UTF_8)
                                    File(captionsDir, "$safeBase.lrc").writeText(captions!!.lrcContent, Charsets.UTF_8)
                                    captionFile = sidecar
                                    captionPath = sidecar.absolutePath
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
                if (f.canonicalPath.startsWith(rootDir.canonicalPath) && f.exists()) {
                    f.delete()
                }
            }
        }
        if (!localAudioPath.isNullOrBlank()) {
            runCatching {
                val base = File(localAudioPath).nameWithoutExtension
                File(audioDir, "$base.lrc").takeIf { it.exists() }?.delete()
                File(captionsDir, "$base.lrc").takeIf { it.exists() }?.delete()
                File(captionsDir, "$base.json").takeIf { it.exists() }?.delete()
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
        onProgress: (PodcastImportProgressEvent) -> Unit,
    ) {
        val parsed = url.toHttpUrlOrNull() ?: error("Invalid audio stream URL")
        val total = parsed.queryParameter("clen")?.toLongOrNull()
        if (total == null || total <= 0L) {
            downloadChunkedStream(jobId, url, partFile, finalFile, userAgent, httpHeaders, false, onProgress)
            return
        }
        check(StatFs(rootDir.absolutePath).availableBytes > total + 160L * 1024L * 1024L) {
            "Insufficient storage for the source audio and MP3. Free some space and retry."
        }
        if (finalFile.isFile && finalFile.length() == total) return
        val chunkSize = 1024L * 1024L
        val identity = "${parsed.queryParameter("itag")}:$total"
        val resumeInfo = File("${partFile.absolutePath}.source")
        if (!resumeInfo.isFile || resumeInfo.readText() != identity || partFile.length() > total) partFile.delete()
        resumeInfo.writeText(identity)
        var written = if (partFile.isFile) partFile.length() else 0L
        val started = System.currentTimeMillis()
        RandomAccessFile(partFile, "rw").use { output ->
            while (written < total) {
                currentCoroutineContext().ensureActive()
                val end = minOf(written + chunkSize - 1L, total - 1L)
                val expected = end - written + 1L
                val chunkUrl = parsed.newBuilder().setQueryParameter("range", "$written-$end").build()
                val request = Request.Builder().url(chunkUrl).header("User-Agent", userAgent)
                    .header("Accept-Encoding", "identity")
                httpHeaders.forEach { (name, value) ->
                    if (!name.equals("Range", true)) request.header(name, value)
                }
                var succeeded = false
                var lastError: Exception? = null
                for (attempt in 0..2) {
                    currentCoroutineContext().ensureActive()
                    try {
                        httpClient.newCall(request.build()).execute().use { response ->
                            check(response.isSuccessful) { "Audio download failed (HTTP ${response.code})" }
                            val body = response.body ?: error("Empty audio response")
                            check(body.contentLength() == expected || body.contentLength() < 0) {
                                "Audio server ignored the requested byte range. Please retry."
                            }
                            val range = response.header("Content-Range")
                            if (range != null) check(range.startsWith("bytes $written-")) { "Unexpected audio byte range" }
                            val bytes = body.byteStream().use { input ->
                                val chunk = ByteArray(expected.toInt())
                                var count = 0
                                while (count < chunk.size) {
                                    currentCoroutineContext().ensureActive()
                                    val read = input.read(chunk, count, chunk.size - count)
                                    check(read > 0) { "Incomplete audio chunk. Please retry." }
                                    count += read
                                }
                                check(input.read() == -1) { "Audio server ignored the requested byte range" }
                                chunk
                            }
                            output.seek(written)
                            output.write(bytes)
                            written += bytes.size
                            succeeded = true
                        }
                        break
                    } catch (error: Exception) {
                        if (error is CancellationException) throw error
                        lastError = error
                        if (attempt < 2) delay(400L * (attempt + 1))
                    }
                }
                if (!succeeded) throw lastError ?: IllegalStateException("Audio download failed")
                val elapsed = (System.currentTimeMillis() - started).coerceAtLeast(1)
                onProgress(PodcastImportProgressEvent(jobId, 4, "Downloading MP3...",
                    downloadedBytes = written, totalBytes = total,
                    speedBytesPerSec = written * 1000L / elapsed,
                    fraction = written.toDouble() / total))
            }
            output.setLength(total)
        }
        check(partFile.length() == total) { "Incomplete audio download" }
        check(partFile.renameTo(finalFile)) { "Unable to save downloaded audio" }
        resumeInfo.delete()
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

    private suspend fun prepareMp3(source: File, target: File, codec: String, title: String, artist: String): Int {
        val pending = File(tmpDir, "${target.name}.encoding.mp3")
        if (codec.equals("mp3", ignoreCase = true)) {
            source.copyTo(pending, overwrite = true)
        } else {
            suspendCancellableCoroutine<Unit> { continuation ->
                val session = FFmpegKit.executeWithArgumentsAsync(arrayOf(
                    "-y", "-nostdin", "-i", source.absolutePath, "-map", "0:a:0", "-vn",
                    "-c:a", "libmp3lame", "-b:a", "320k", "-threads", "2",
                    "-metadata", "title=$title", "-metadata", "artist=$artist",
                    "-id3v2_version", "3", pending.absolutePath,
                )) { finished ->
                    if (continuation.isActive) {
                        if (ReturnCode.isSuccess(finished.returnCode)) continuation.resume(Unit)
                        else continuation.resumeWithException(IllegalStateException("MP3 conversion failed. Retry the import."))
                    }
                }
                continuation.invokeOnCancellation { FFmpegKit.cancel(session.sessionId) }
            }
        }
        currentCoroutineContext().ensureActive()
        val retriever = MediaMetadataRetriever()
        val bitrate: Int
        try {
            retriever.setDataSource(pending.absolutePath)
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            check(duration > 0L && retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) == "audio/mpeg") {
                "The MP3 could not be verified for playback."
            }
            bitrate = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull() ?: 0
        } finally { retriever.release() }
        check(pending.renameTo(target)) { "Unable to save MP3. Check available storage." }
        source.delete()
        return bitrate
    }

    private fun downloadArtwork(baseName: String, artworkUrl: String?): File? {
        val url = artworkUrl?.trim()?.takeIf { it.startsWith("http://") || it.startsWith("https://") } ?: return null
        return runCatching {
            val req = Request.Builder()
                .url(url)
                .get()
                .header("User-Agent", "Muses/1.0 (Android; PodcastyEngine)")
                .build()
            httpClient.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return@use null
                val body = res.body ?: return@use null
                val maxArtworkBytes = 10 * 1024 * 1024
                if (body.contentLength() > maxArtworkBytes) return@use null
                val bytes = ByteArrayOutputStream().use { output ->
                    body.byteStream().use { input ->
                        val chunk = ByteArray(16 * 1024)
                        while (true) {
                            val count = input.read(chunk)
                            if (count < 0) break
                            if (output.size() + count > maxArtworkBytes) {
                                throw java.io.IOException("Artwork exceeds 10 MB")
                            }
                            output.write(chunk, 0, count)
                        }
                    }
                    output.toByteArray()
                }
                if (bytes.isEmpty()) return@use null
                // Decode at cover size before cropping to avoid retaining a full-resolution
                // landscape thumbnail in native memory. Cropping preserves proportions.
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@use null
                val shortest = minOf(bounds.outWidth, bounds.outHeight)
                var sample = 1
                while (shortest / (sample * 2) >= 768) sample *= 2
                val options = BitmapFactory.Options().apply { inSampleSize = sample }
                val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                    ?: return@use null
                try {
                    val side = minOf(decoded.width, decoded.height)
                    val square = Bitmap.createBitmap(
                        decoded,
                        (decoded.width - side) / 2,
                        (decoded.height - side) / 2,
                        side,
                        side,
                    )
                    try {
                        File(artworkDir, "$baseName.jpg").apply {
                            outputStream().buffered().use { output ->
                                check(square.compress(Bitmap.CompressFormat.JPEG, 92, output))
                            }
                        }
                    } finally {
                        if (square !== decoded) square.recycle()
                    }
                } finally {
                    decoded.recycle()
                }
            }
        }.getOrNull()
    }

    private fun ensureMinimumFreeSpace() {
        val stat = StatFs(rootDir.absolutePath)
        val availBytes = stat.availableBytes
        if (availBytes < 50L * 1024L * 1024L) {
            throw IllegalStateException("Insufficient storage space (at least 50 MB free required).")
        }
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
