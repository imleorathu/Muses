/*
 * Muses — Flutter MethodChannel & EventChannel Bridge for Podcasty Engines
 * Licensed under GNU GPL v3.0.
 */
package com.musesapp.muses.podcasty

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

object PodcastyPlatformPlugin {
    private const val METHOD_CHANNEL = "com.musesapp.muses/podcasty"
    private const val EVENT_CHANNEL = "com.musesapp.muses/podcasty_progress"

    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val activeJobs = ConcurrentHashMap<String, Job>()

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var engine: PodcastDownloadEngine? = null

    @Volatile
    private var captionExtractor: YouTubeCaptionExtractor? = null

    @Volatile
    private var streamResolver: YouTubeAudioStreamResolver? = null

    fun attach(appContext: Context, messenger: BinaryMessenger) {
        val ctx = appContext.applicationContext
        if (captionExtractor == null) captionExtractor = YouTubeCaptionExtractor()
        if (streamResolver == null) streamResolver = YouTubeAudioStreamResolver(ctx)
        if (engine == null) {
            engine = PodcastDownloadEngine(
                context = ctx,
                captionExtractor = captionExtractor!!,
                streamResolver = streamResolver!!,
            ).also { created -> scope.launch { created.repairSavedEpisodeSeeking() } }
        }

        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            },
        )

        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            handleCall(call, result)
        }
    }

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        val eng = engine ?: run {
            result.error("NOT_INITIALIZED", "Podcasty engine not initialized", null)
            return
        }
        val cap = captionExtractor!!
        val resolver = streamResolver!!

        when (call.method) {
            "readCaptionDocument" -> {
                val path = call.argument<String>("localAudioPath").orEmpty()
                scope.launch {
                    try { postSuccess(result, eng.readCaptionDocument(path)) }
                    catch (error: Exception) { postError(result, "CAPTION_READ_FAILED", error.message ?: "Could not read captions") }
                }
            }
            "prepareEpisodeArtwork" -> {
                val path = call.argument<String>("artworkPath").orEmpty()
                scope.launch {
                    try { postSuccess(result, eng.prepareEpisodeArtwork(path)) }
                    catch (error: Exception) { postError(result, "ARTWORK_FAILED", error.message ?: "Could not prepare artwork") }
                }
            }
            "analyzeUrl" -> {
                val url = call.argument<String>("url").orEmpty()
                scope.launch {
                    try {
                        val payload = analyzeUrlInternal(url, cap, resolver)
                        postSuccess(result, payload)
                    } catch (err: Exception) {
                        postError(result, "ANALYZE_FAILED", err.message ?: "Could not analyze URL")
                    }
                }
            }

            "startImport" -> {
                val jobId = call.argument<String>("jobId")?.takeIf { it.isNotBlank() }
                    ?: UUID.randomUUID().toString()
                val sourceType = call.argument<String>("sourceType") ?: "youtube"
                val url = call.argument<String>("url").orEmpty()
                val preferredAudioTrackId = call.argument<String>("preferredAudioTrackId")
                val preferredCaptionLanguage = call.argument<String>("preferredCaptionLanguage")
                val extractCaptions = call.argument<Boolean>("extractCaptions") ?: true

                val job = scope.launch {
                    try {
                        val importResult = if (sourceType == "youtube") {
                            eng.importYouTube(
                                jobId = jobId,
                                urlOrVideoId = url,
                                preferredAudioTrackId = preferredAudioTrackId,
                                preferredCaptionLanguage = preferredCaptionLanguage,
                                preferredCaptionTrackId = call.argument<String>("preferredCaptionTrackId"),
                                extractCaptions = extractCaptions,
                                onProgress = ::emitProgress,
                            )
                        } else {
                            eng.importDirectOrRssEpisode(
                                jobId = jobId,
                                episodeId = call.argument<String>("episodeId") ?: "ep_${UUID.randomUUID()}",
                                podcastId = call.argument<String>("podcastId") ?: "pod_${sourceType}",
                                title = call.argument<String>("title") ?: "Imported Podcast",
                                channelName = call.argument<String>("channelName") ?: "Podcast",
                                description = call.argument<String>("description").orEmpty(),
                                audioUrl = call.argument<String>("audioUrl") ?: url,
                                sourceUrl = url,
                                sourceType = sourceType,
                                artworkUrl = call.argument<String>("artworkUrl"),
                                durationMs = (call.argument<Number>("durationMs")?.toLong()) ?: 0L,
                                publishedAtMs = (call.argument<Number>("publishedAtMs")?.toLong())
                                    ?: System.currentTimeMillis(),
                                transcriptUrl = call.argument<String>("transcriptUrl"),
                                transcriptMimeType = call.argument<String>("transcriptMimeType"),
                                transcriptLanguage = preferredCaptionLanguage
                                    ?: call.argument<String>("transcriptLanguage")
                                    ?: "en",
                                extractCaptions = extractCaptions,
                                onProgress = ::emitProgress,
                            )
                        }

                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = jobId,
                                stageIndex = 8,
                                stageName = "Import completed",
                                downloadedBytes = importResult.fileSizeBytes,
                                totalBytes = importResult.fileSizeBytes,
                                fraction = 1.0,
                                status = "completed",
                                resultPayload = importResult.toMap(),
                            ),
                        )
                    } catch (_: CancellationException) {
                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = jobId,
                                stageIndex = 0,
                                stageName = "Import cancelled",
                                status = "cancelled",
                            ),
                        )
                    } catch (err: Exception) {
                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = jobId,
                                stageIndex = 0,
                                stageName = "Import failed",
                                status = "failed",
                                errorMessage = err.message ?: "Podcast import failed",
                            ),
                        )
                    } finally {
                        activeJobs.remove(jobId)
                    }
                }
                activeJobs[jobId] = job
                result.success(mapOf("jobId" to jobId))
            }

            "cancelImport" -> {
                val jobId = call.argument<String>("jobId").orEmpty()
                val job = activeJobs.remove(jobId)
                job?.cancel()
                result.success(job != null)
            }

            "extractCaptions" -> {
                val localAudioPath = call.argument<String>("localAudioPath").orEmpty()
                val videoId = call.argument<String>("videoId")
                val transcriptUrl = call.argument<String>("transcriptUrl")
                val preferredLanguage = call.argument<String>("preferredLanguage")
                scope.launch {
                    try {
                        val map = eng.extractCaptionsForExistingEpisode(
                            localAudioPath = localAudioPath,
                            videoId = videoId,
                            transcriptUrl = transcriptUrl,
                            preferredLanguage = preferredLanguage,
                            preferredTrackId = call.argument<String>("preferredTrackId"),
                        )
                        postSuccess(result, map)
                    } catch (err: Exception) {
                        postError(result, "CAPTION_FAILED", err.message ?: "Caption extraction failed")
                    }
                }
            }

            "deleteEpisodeFiles" -> {
                val localAudioPath = call.argument<String>("localAudioPath")
                val artworkPath = call.argument<String>("artworkPath")
                val captionPath = call.argument<String>("captionPath")
                scope.launch {
                    eng.deleteEpisodeFiles(localAudioPath, artworkPath, captionPath)
                    postSuccess(result, true)
                }
            }

            "cleanTempFiles" -> {
                scope.launch {
                    eng.cleanTempFiles()
                    postSuccess(result, true)
                }
            }

            "analyzePlaylist" -> {
                val playlistUrl = call.argument<String>("url").orEmpty()
                scope.launch {
                    try {
                        val payload = resolver.analyzePlaylist(playlistUrl)
                        val playlistInfo = payload.getOrThrow()
                        postSuccess(result, playlistInfoToMap(playlistInfo))
                    } catch (err: Exception) {
                        postError(result, "PLAYLIST_ANALYZE_FAILED", err.message ?: "Could not analyze playlist")
                    }
                }
            }

            "importPlaylist" -> {
                val playlistId = call.argument<String>("playlistId") ?: ""
                val playlistTitle = call.argument<String>("playlistTitle") ?: "YouTube Playlist"
                val playlistChannel = call.argument<String>("playlistChannel") ?: "YouTube"
                val playlistThumbnail = call.argument<String>("thumbnailUrl")
                val videoIds = call.argument<List<String>>("videoIds") ?: emptyList()
                val preferredCaptionLanguage = call.argument<String>("preferredCaptionLanguage")
                val extractCaptions = call.argument<Boolean>("extractCaptions") ?: true

                val playlistInfo = PlaylistInfo(
                    playlistId = playlistId,
                    playlistTitle = playlistTitle,
                    playlistChannel = playlistChannel,
                    playlistThumbnail = playlistThumbnail,
                    itemCount = videoIds.size,
                    items = videoIds.map { vid ->
                        PlaylistItemInfo(
                            videoId = vid,
                            title = "",
                            channelName = playlistChannel,
                            durationMs = 0,
                            thumbnailUrl = null,
                            url = "https://www.youtube.com/watch?v=$vid",
                        )
                    },
                )

                scope.launch {
                    try {
                        val playlistResult = eng.importPlaylist(
                            playlistInfo = playlistInfo,
                            selectedVideoIds = videoIds,
                            preferredCaptionLanguage = preferredCaptionLanguage,
                            extractCaptions = extractCaptions,
                            onProgress = ::emitProgress,
                        )
                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = "playlist_${playlistInfo.playlistId}",
                                stageIndex = 10,
                                stageName = "Playlist import complete",
                                downloadedBytes = 0L,
                                totalBytes = 0L,
                                fraction = 1.0,
                                status = "completed",
                                resultPayload = playlistResult.toMap(),
                            ),
                        )
                    } catch (_: CancellationException) {
                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = "playlist_${playlistInfo.playlistId}",
                                stageIndex = 0,
                                stageName = "Playlist import cancelled",
                                status = "cancelled",
                            ),
                        )
                    } catch (err: Exception) {
                        emitProgress(
                            PodcastImportProgressEvent(
                                jobId = "playlist_${playlistInfo.playlistId}",
                                stageIndex = 0,
                                stageName = "Playlist import failed",
                                status = "failed",
                                errorMessage = err.message ?: "Playlist import failed",
                            ),
                        )
                    } finally {
                        activeJobs.remove("playlist_${playlistInfo.playlistId}")
                    }
                }
                result.success(mapOf("jobId" to "playlist_${playlistInfo.playlistId}"))
            }

            else -> result.notImplemented()
        }
    }

    private suspend fun analyzeUrlInternal(
        rawUrl: String,
        cap: YouTubeCaptionExtractor,
        resolver: YouTubeAudioStreamResolver,
    ): Map<String, Any?> {
        val detected = PodcastUrlDetector.detect(rawUrl).getOrThrow()
        return when (detected.type) {
            DetectedPodcastUrlType.YouTubePlaylist -> {
                val playlistUrl = detected.normalizedUrl
                val playlistInfo = resolver.analyzePlaylist(playlistUrl).getOrThrow()
                mapOf(
                    "sourceType" to "youtube_playlist",
                    "normalizedUrl" to playlistUrl,
                    "playlistId" to playlistInfo.playlistId,
                    "playlistTitle" to playlistInfo.playlistTitle,
                    "playlistChannel" to playlistInfo.playlistChannel,
                    "playlistThumbnail" to playlistInfo.playlistThumbnail,
                    "itemCount" to playlistInfo.itemCount,
                    "items" to playlistInfo.items.map { item ->
                        mapOf(
                            "videoId" to item.videoId,
                            "title" to item.title,
                            "channelName" to item.channelName,
                            "durationMs" to item.durationMs,
                            "thumbnailUrl" to item.thumbnailUrl,
                            "url" to item.url,
                        )
                    },
                    "audioTracks" to emptyList<Map<String, Any?>>(),
                    "captionTracks" to emptyList<Map<String, Any?>>(),
                    "episodes" to emptyList<Map<String, Any?>>(),
                )
            }
            DetectedPodcastUrlType.YouTube -> {
                val videoId = detected.youtubeVideoId!!
                coroutineScope {
                    val metaResult = async {
                        runCatching { cap.inspectVideo(videoId) }
                    }
                    val meta = metaResult.await().getOrNull()
                    val streamResult = async {
                        resolver.resolve(videoId, null, meta?.audioTrackHints.orEmpty())
                    }
                    val stream = streamResult.await().getOrThrow()

                    val title = meta?.title?.takeIf { it.isNotBlank() }
                        ?: stream?.title
                        ?: "YouTube Podcast ($videoId)"
                    val channel = meta?.channelName?.takeIf { it.isNotBlank() }
                        ?: stream?.channelName
                        ?: "YouTube Channel"
                    val durationMs = meta?.durationMs?.takeIf { it > 0L } ?: (stream?.durationMs ?: 0L)
                    val thumb = meta?.thumbnailUrl ?: stream?.thumbnailUrl

                    // Audio tracks are described from audio metadata alone; the
                    // caption tracks never name or choose the audio language.
                    val audioTracks = stream?.availableTracks.orEmpty().map { t ->
                        mapOf(
                            "trackId" to t.trackId,
                            "youTubeTrackId" to t.youTubeTrackId,
                            "languageCode" to t.languageCode,
                            "displayName" to t.displayName,
                            "kind" to t.kind.name.lowercase(),
                            "isOriginal" to t.isOriginal,
                            "isAutoDubbed" to t.isAutoDubbed,
                            "isDubbed" to t.isDubbed,
                            "bitrateKbps" to t.bestBitrateKbps,
                            "codec" to t.codec,
                            "container" to t.mimeType.substringAfter('/', ""),
                            "formatId" to t.bestFormatId,
                        )
                    }
                    val originalCaptions = meta?.let {
                        runCatching {
                            cap.selectCaptionTrack(it.captionTracks, null, null, cap.originalLanguage(it.audioTrackHints))
                        }.getOrNull()
                    }
                    val captionTracks = meta?.captionTracks.orEmpty().map { c ->
                        mapOf(
                            "languageCode" to c.languageCode,
                            "displayName" to c.displayName,
                            "isAutoGenerated" to c.isAutoGenerated,
                            "vssId" to c.trackId,
                            "translationLanguage" to c.translationLanguage,
                            "isOriginal" to (c == originalCaptions),
                        )
                    }

                    mapOf(
                        "sourceType" to "youtube",
                        "normalizedUrl" to detected.normalizedUrl,
                        "videoId" to videoId,
                        "isShorts" to detected.isYouTubeShorts,
                        "title" to title,
                        "channelName" to channel,
                        "description" to (meta?.description?.takeIf { it.isNotBlank() } ?: stream?.description.orEmpty()),
                        "artworkUrl" to thumb,
                        "durationMs" to durationMs,
                        "audioTracks" to audioTracks,
                        "audioTrackChoiceRequired" to (stream?.needsAudioTrackChoice == true),
                        "selectedAudioTrackId" to stream?.audioTrackId?.takeUnless { stream.needsAudioTrackChoice },
                        "originalAudioLanguage" to stream?.originalLanguageCode,
                        "audioSelectionReason" to stream?.selectionReason,
                        "captionTracks" to captionTracks,
                        "episodes" to emptyList<Map<String, Any?>>(),
                    )
                }
            }

            DetectedPodcastUrlType.DirectAudio -> {
                val title = RssAndAtomFeedParser.deriveTitleFromAudioUrl(detected.normalizedUrl)
                val host = runCatching { java.net.URI(detected.normalizedUrl).host.orEmpty().removePrefix("www.") }
                    .getOrDefault("Direct Audio")
                mapOf(
                    "sourceType" to "direct",
                    "normalizedUrl" to detected.normalizedUrl,
                    "title" to title,
                    "channelName" to host.ifBlank { "Direct Audio" },
                    "description" to "",
                    "artworkUrl" to null,
                    "durationMs" to 0L,
                    "audioTracks" to emptyList<Map<String, Any?>>(),
                    "captionTracks" to emptyList<Map<String, Any?>>(),
                    "episodes" to emptyList<Map<String, Any?>>(),
                )
            }

            DetectedPodcastUrlType.RssOrAtomFeed -> {
                when (val inspected = RssAndAtomFeedParser.fetchAndInspect(detected.normalizedUrl).getOrThrow()) {
                    is InspectedRemoteSource.DirectAudio -> mapOf(
                        "sourceType" to "direct",
                        "normalizedUrl" to inspected.audioUrl,
                        "title" to inspected.title,
                        "channelName" to inspected.creator,
                        "description" to "",
                        "artworkUrl" to null,
                        "durationMs" to 0L,
                        "audioTracks" to emptyList<Map<String, Any?>>(),
                        "captionTracks" to emptyList<Map<String, Any?>>(),
                        "episodes" to emptyList<Map<String, Any?>>(),
                    )

                    is InspectedRemoteSource.RssOrAtom -> {
                        val feed = inspected.feed
                        val episodesList = feed.episodes.map { ep ->
                            mapOf(
                                "guid" to ep.guid,
                                "title" to ep.title,
                                "description" to ep.description.take(400),
                                "audioUrl" to ep.audioUrl,
                                "durationMs" to ep.durationMs,
                                "publishedAtMs" to ep.publishedAtMs,
                                "artworkUrl" to (ep.artworkUrl ?: feed.artworkUrl),
                                "transcriptUrl" to ep.transcriptUrl,
                                "transcriptMimeType" to ep.transcriptMimeType,
                                "transcriptLanguage" to ep.transcriptLanguage,
                            )
                        }
                        mapOf(
                            "sourceType" to "rss",
                            "normalizedUrl" to feed.feedUrl,
                            "title" to feed.title,
                            "channelName" to feed.author,
                            "description" to feed.description.take(500),
                            "artworkUrl" to feed.artworkUrl,
                            "durationMs" to 0L,
                            "audioTracks" to emptyList<Map<String, Any?>>(),
                            "captionTracks" to emptyList<Map<String, Any?>>(),
                            "episodes" to episodesList,
                        )
                    }
                }
            }
        }
    }

    private fun PodcastImportResult.toMap(): Map<String, Any?> = mapOf(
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
    )

    private fun PlaylistImportResult.toMap(): Map<String, Any?> = mapOf(
        "playlistId" to playlistId,
        "playlistTitle" to playlistTitle,
        "totalItems" to totalItems,
        "completedItems" to completedItems,
        "failedItems" to failedItems,
        "itemResults" to itemResults.map { item ->
            mapOf(
                "videoId" to item.videoId,
                "title" to item.title,
                "channelName" to item.channelName,
                "localAudioPath" to item.localAudioPath,
                "artworkPath" to item.artworkPath,
                "captionPath" to item.captionPath,
                "durationMs" to item.durationMs,
                "status" to item.status,
                "errorMessage" to item.errorMessage,
            )
        },
    )

    private fun playlistInfoToMap(info: PlaylistInfo): Map<String, Any?> = mapOf(
        "playlistId" to info.playlistId,
        "playlistTitle" to info.playlistTitle,
        "playlistChannel" to info.playlistChannel,
        "playlistThumbnail" to info.playlistThumbnail,
        "itemCount" to info.itemCount,
        "items" to info.items.map { item ->
            mapOf(
                "videoId" to item.videoId,
                "title" to item.title,
                "channelName" to item.channelName,
                "durationMs" to item.durationMs,
                "thumbnailUrl" to item.thumbnailUrl,
                "url" to item.url,
            )
        },
    )

    private fun emitProgress(event: PodcastImportProgressEvent) {
        val map = mapOf(
            "jobId" to event.jobId,
            "stageIndex" to event.stageIndex,
            "stageName" to event.stageName,
            "downloadedBytes" to event.downloadedBytes,
            "totalBytes" to event.totalBytes,
            "speedBytesPerSec" to event.speedBytesPerSec,
            "fraction" to event.fraction,
            "status" to event.status,
            "errorMessage" to event.errorMessage,
            "resultPayload" to event.resultPayload,
            "state" to event.state,
            "track" to event.track,
            "trackFraction" to event.trackFraction,
        )
        mainHandler.post {
            runCatching { eventSink?.success(map) }
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }
}
