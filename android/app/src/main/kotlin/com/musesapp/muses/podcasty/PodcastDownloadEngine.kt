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
    val stageIndex: Int, // 1..8
    val stageName: String,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val speedBytesPerSec: Long = 0L,
    val fraction: Double = 0.0,
    val status: String = "running", // running, completed, failed, cancelled
    val errorMessage: String? = null,
    val resultPayload: Map<String, Any?>? = null,
)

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

            onProgress(PodcastImportProgressEvent(jobId, 1, "Analyzing podcast URL", fraction = 0.04))
            val inspected = runCatching { captionExtractor.inspectVideo(videoId) }.getOrNull()

            onProgress(PodcastImportProgressEvent(jobId, 2, "Retrieving podcast information", fraction = 0.10))
            onProgress(PodcastImportProgressEvent(jobId, 3, "Selecting audio source", fraction = 0.15))

            coroutineScope {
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
                        runCatching {
                            captionExtractor.extractCaptions(videoId, preferredCaptionLanguage)
                        }.fold(
                            onSuccess = { it to null },
                            onFailure = { null to (it.localizedMessage ?: "Caption extraction failed") },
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

                val ext = resolveAudioExtension(stream.mimeType, null)
                val safeBase = buildSafeBaseName(title, videoId)
                val finalAudioFile = File(audioDir, "$safeBase.$ext")
                val partAudioFile = File(tmpDir, "$safeBase.$ext.part")

                val artworkDeferred = async {
                    downloadArtwork(safeBase, thumbUrl)
                }

                // Stage 4: Stream-based chunked HTTP Range download (Podcasty yt-dlp HttpFD)
                downloadChunkedStream(
                    jobId = jobId,
                    url = stream.url,
                    partFile = partAudioFile,
                    finalFile = finalAudioFile,
                    userAgent = stream.userAgent ?: MobileDownloadUserAgent,
                    onProgress = onProgress,
                )

                // Stage 5: Caption extraction result
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 5,
                        stageName = "Extracting captions",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.88,
                    ),
                )
                val (captions, captionError) = captionDeferred.await()

                // Stage 6: Processing metadata & artwork
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 6,
                        stageName = "Processing metadata and artwork",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.94,
                    ),
                )
                val artworkFile = artworkDeferred.await()

                // Write sidecar .lrc next to audio AND in captions/ so Muses's lyrics engine loads it immediately
                var captionFile: File? = null
                if (captions != null && captions.lrcContent.isNotBlank()) {
                    val sidecar = File(audioDir, "$safeBase.lrc")
                    sidecar.writeText(captions.lrcContent, Charsets.UTF_8)
                    val backup = File(captionsDir, "$safeBase.lrc")
                    backup.writeText(captions.lrcContent, Charsets.UTF_8)
                    captionFile = sidecar
                }

                // Stage 7: Saving podcast
                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 7,
                        stageName = "Saving podcast",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.98,
                    ),
                )

                PodcastImportResult(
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
                    captionLanguage = captions?.languageCode,
                    captionPath = captionFile?.absolutePath,
                    captionFormat = captions?.format,
                    captionCueCount = captions?.cueCount ?: 0,
                    captionWarning = captionError,
                    fileSizeBytes = finalAudioFile.length(),
                )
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
            onProgress(PodcastImportProgressEvent(jobId, 3, "Selecting audio source", fraction = 0.12))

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

                downloadResumableAudio(
                    jobId = jobId,
                    url = audioUrl,
                    partFile = partAudioFile,
                    finalFile = finalAudioFile,
                    onProgress = onProgress,
                )

                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 5,
                        stageName = "Extracting captions",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.88,
                    ),
                )
                val (captions, captionError) = captionDeferred.await()

                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 6,
                        stageName = "Processing metadata and artwork",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.94,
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

                onProgress(
                    PodcastImportProgressEvent(
                        jobId = jobId,
                        stageIndex = 7,
                        stageName = "Saving podcast",
                        downloadedBytes = finalAudioFile.length(),
                        totalBytes = finalAudioFile.length(),
                        fraction = 0.98,
                    ),
                )

                PodcastImportResult(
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
            }
        }
    }

    fun cleanTempFiles() {
        tmpDir.listFiles()?.forEach { file ->
            runCatching { file.delete() }
        }
    }

    /**
     * Port of Podcasty's `YouTubeMusicDownloadManager.downloadStreamChunked` (yt-dlp HttpFD).
     */
    private suspend fun downloadChunkedStream(
        jobId: String,
        url: String,
        partFile: File,
        finalFile: File,
        userAgent: String,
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

                    val chunkSpan = Random.nextLong((baseChunkSize * 95) / 100, baseChunkSize + 1)
                    val rangeStart = downloadedBytes
                    val rangeEnd = if (totalContentLength > 0L) {
                        minOf(rangeStart + chunkSpan - 1L, totalContentLength - 1L)
                    } else {
                        rangeStart + chunkSpan - 1L
                    }

                    val request = Request.Builder()
                        .url(url)
                        .get()
                        .header("Accept-Encoding", "identity")
                        .header("User-Agent", userAgent)
                        .header("Range", "bytes=$rangeStart-$rangeEnd")
                        .build()

                    val chunkResult = runCatching {
                        httpClient.newCall(request).execute().use { response ->
                            if (response.code == 416) return@use -1L
                            if (!response.isSuccessful && response.code != 206) {
                                throw IllegalStateException("Audio download failed (HTTP ${response.code})")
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
                            raf.seek(downloadedBytes)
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
                }
            }

            if (!partFile.exists() || partFile.length() <= 0L) {
                throw IllegalStateException("Downloaded audio file was empty.")
            }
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
            mime.contains("webm") || mime.contains("opus") -> return "opus"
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
