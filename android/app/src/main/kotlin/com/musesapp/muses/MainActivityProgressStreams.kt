package com.musesapp.muses

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.lang.ref.WeakReference

private val LIBRARY_SCAN_PROGRESS_STREAM_CHANNEL =
    "com.musesapp.muses/library_scan_progress_stream"
// A progress bar can't show sub-second granularity; 400ms halves the
// disk-read wakeups during a scan vs the previous 200ms.
private val LIBRARY_SCAN_PROGRESS_STREAM_POLLING_INTERVAL_MS = 400L

private class ProgressStreams(messenger: BinaryMessenger) {
    val messenger = WeakReference(messenger)
    val libraryScans = ProgressStreamRelay(
        MainActivity::startLibraryScanProgressStream,
        MainActivity::stopLibraryScanProgressStream,
    )

    init {
        EventChannel(messenger, LIBRARY_SCAN_PROGRESS_STREAM_CHANNEL)
            .setStreamHandler(libraryScans)
    }
}

// Registered once per engine. A handler registered again for each Activity
// has no sink for the stream Dart still listens to, so its cancel fails.
private var progressStreams: ProgressStreams? = null

internal fun MainActivity.attachProgressStreams(messenger: BinaryMessenger) {
    val streams = progressStreams?.takeIf { it.messenger.get() === messenger }
        ?: ProgressStreams(messenger).also { progressStreams = it }
    streams.libraryScans.attach(this)
}

internal fun MainActivity.detachProgressStreams() {
    val streams = progressStreams
    if (streams == null) {
        stopLibraryScanProgressStream()
        return
    }
    streams.libraryScans.detach(this)
}

private fun MainActivity.startLibraryScanProgressStream(sink: EventChannel.EventSink) {
    stopLibraryScanProgressStream()
    libraryScanProgressEventSink = sink
    lastLibraryScanProgressPayload = null
    libraryScanProgressStreamJob = scope.launch {
        try {
            val (initialPayload, parsedInitial) = withContext(Dispatchers.IO) {
                val raw = readLibraryScanProgressJsonForStream()
                raw to parseJsonPayload(raw)
            }
            if (!isActive || libraryScanProgressEventSink !== sink) return@launch
            lastLibraryScanProgressPayload = initialPayload
            sink.success(parsedInitial)
        } catch (e: Exception) {
            android.util.Log.w(
                "Muses",
                "Library scan progress initial poll failed: ${e.message}",
            )
        }
        while (isActive && libraryScanProgressEventSink === sink) {
            try {
                val previous = lastLibraryScanProgressPayload
                val update = withContext(Dispatchers.IO) {
                    val raw = readLibraryScanProgressJsonForStream()
                    if (raw == previous) null else raw to parseJsonPayload(raw)
                }
                if (!isActive || libraryScanProgressEventSink !== sink) break
                if (update != null) {
                    lastLibraryScanProgressPayload = update.first
                    sink.success(update.second)
                }
            } catch (e: Exception) {
                android.util.Log.w(
                    "Muses",
                    "Library scan progress stream poll failed: ${e.message}",
                )
            }
            delay(LIBRARY_SCAN_PROGRESS_STREAM_POLLING_INTERVAL_MS)
        }
    }
}

internal fun MainActivity.stopLibraryScanProgressStream() {
    libraryScanProgressStreamJob?.cancel()
    libraryScanProgressStreamJob = null
    libraryScanProgressEventSink = null
    lastLibraryScanProgressPayload = null
}
