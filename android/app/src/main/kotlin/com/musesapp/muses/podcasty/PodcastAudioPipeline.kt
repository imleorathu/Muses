/*
 * Muses — podcast audio pipeline: parallel byte-range download of a YouTube
 * audio-only stream, and an MP3 encode that starts on the first bytes instead
 * of after the last one.
 */
package com.musesapp.muses.podcasty

import android.content.Context
import com.antonkarpenko.ffmpegkit.FFmpegKit
import com.antonkarpenko.ffmpegkit.FFmpegKitConfig
import com.antonkarpenko.ffmpegkit.ReturnCode
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.FileWriter
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer

/**
 * Downloads a stream of known length ([total] bytes, YouTube's `clen`) as
 * fixed-size byte ranges over [workers] connections at once.
 *
 * Ranges are small (512 KiB) so that, on a slow line shared by the workers,
 * the start of the file is whole within seconds and the encoder never waits
 * long for its next bytes: with 2 MiB ranges on a 2 Mbit/s LTE line the
 * encoder started 22 s late and finished 17 s after the download.
 *
 * YouTube serves each audio range at a bounded rate per connection, so one
 * range after another leaves most of the line idle: a 28-minute episode took
 * 96.6 s that way on a Redmi 23129RA5FL. Ranges are handed out in order, so
 * the file fills from its start and [onProgress] reports how much of it is
 * whole from byte 0 ("contiguous"), which the streaming encoder reads.
 *
 * Finished ranges are listed next to the partial file, so a retry, after the
 * stream URL expired and was resolved again, fetches only what is missing.
 */
internal class ParallelRangeDownload(
    private val httpClient: OkHttpClient,
    private val workers: Int = 4,
    private val chunkSize: Long = 512L * 1024L,
) {
    suspend fun download(
        url: HttpUrl,
        total: Long,
        partFile: File,
        finalFile: File,
        userAgent: String,
        httpHeaders: Map<String, String>,
        onProgress: (downloaded: Long, contiguous: Long) -> Unit,
    ) = coroutineScope {
        val identityFile = File("${partFile.absolutePath}.source")
        val doneFile = File("${partFile.absolutePath}.chunks")
        val identity = "${url.queryParameter("itag")}:$total:$chunkSize"
        val chunkCount = ((total + chunkSize - 1L) / chunkSize).toInt()
        val done = BooleanArray(chunkCount)
        val resumable = identityFile.isFile && identityFile.readText() == identity &&
            partFile.isFile && partFile.length() <= total
        if (resumable) {
            if (doneFile.isFile) {
                doneFile.forEachLine { line ->
                    line.trim().toIntOrNull()?.takeIf { it in 0 until chunkCount }?.let { done[it] = true }
                }
            }
        } else {
            partFile.delete()
            doneFile.delete()
        }
        identityFile.writeText(identity)

        fun startOf(index: Int) = index * chunkSize
        fun lengthOf(index: Int) = minOf(chunkSize, total - startOf(index))

        RandomAccessFile(partFile, "rw").use { output ->
            output.setLength(total)
            val channel = output.channel
            val lock = Any()
            var downloaded = (0 until chunkCount).filter { done[it] }.sumOf { lengthOf(it) }
            var whole = 0
            while (whole < chunkCount && done[whole]) whole++
            fun contiguous() = if (whole == chunkCount) total else startOf(whole)
            onProgress(downloaded, contiguous())

            val pending = Channel<Int>(Channel.UNLIMITED)
            for (index in 0 until chunkCount) if (!done[index]) pending.trySend(index)
            pending.close()

            FileWriter(doneFile, true).use { doneLog ->
                (1..workers.coerceAtLeast(1)).map {
                    async(Dispatchers.IO) {
                        for (index in pending) {
                            val start = startOf(index)
                            val bytes = fetchRange(url, start, lengthOf(index), userAgent, httpHeaders)
                            val buffer = ByteBuffer.wrap(bytes)
                            var position = start
                            while (buffer.hasRemaining()) position += channel.write(buffer, position)
                            synchronized(lock) {
                                done[index] = true
                                downloaded += bytes.size
                                while (whole < chunkCount && done[whole]) whole++
                                doneLog.write("$index\n")
                                doneLog.flush()
                                onProgress(downloaded, contiguous())
                            }
                        }
                    }
                }.awaitAll()
            }
        }
        check(partFile.length() == total) { "Incomplete audio download" }
        if (finalFile.exists()) finalFile.delete()
        check(partFile.renameTo(finalFile)) { "Unable to save downloaded audio" }
        identityFile.delete()
        doneFile.delete()
    }

    /** One range, read whole so a short or ignored range is never written. */
    private suspend fun fetchRange(
        url: HttpUrl,
        start: Long,
        length: Long,
        userAgent: String,
        httpHeaders: Map<String, String>,
    ): ByteArray {
        val end = start + length - 1L
        val request = Request.Builder()
            .url(url.newBuilder().setQueryParameter("range", "$start-$end").build())
            .header("User-Agent", userAgent)
            .header("Accept-Encoding", "identity")
        httpHeaders.forEach { (name, value) ->
            if (!name.equals("Range", true) && !name.equals("User-Agent", true)) request.header(name, value)
        }
        var lastError: Exception? = null
        for (attempt in 0..2) {
            currentCoroutineContext().ensureActive()
            try {
                httpClient.newCall(request.build()).execute().use { response ->
                    // An expired or refused URL is resolved again by the caller,
                    // which looks for these codes in the message.
                    if (response.code == 403 || response.code == 429 || response.code == 400) {
                        throw RangeRefusedException("Audio download failed (HTTP ${response.code})")
                    }
                    check(response.isSuccessful) { "Audio download failed (HTTP ${response.code})" }
                    val body = response.body ?: error("Empty audio response")
                    check(body.contentLength() == length || body.contentLength() < 0) {
                        "Audio server ignored the requested byte range. Please retry."
                    }
                    val range = response.header("Content-Range")
                    if (range != null) check(range.startsWith("bytes $start-")) { "Unexpected audio byte range" }
                    return body.byteStream().use { input ->
                        val chunk = ByteArray(length.toInt())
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
                }
            } catch (error: Exception) {
                if (error is CancellationException || error is RangeRefusedException) throw error
                lastError = error
                if (attempt < 2) delay(400L * (attempt + 1))
            }
        }
        throw lastError ?: IllegalStateException("Audio download failed")
    }
}

/** The stream URL was refused (expired or rate limited); resolve it again. */
internal class RangeRefusedException(message: String) : IllegalStateException(message)

/**
 * Encodes the source audio to MP3 while it downloads: FFmpeg reads a named
 * pipe that is fed the file's bytes in order as soon as they are whole on
 * disk. The encode used to start only after the download, and took 50.6 s on
 * its own for a 28-minute episode (LAME at 32.7x real time).
 *
 * Only containers that can be read front to back work this way (YouTube's
 * DASH audio is); [await] answers false whenever the encode did not finish
 * cleanly, and the caller then encodes the finished file as before.
 */
internal class StreamingMp3Encode(
    private val context: Context,
    private val output: File,
    private val title: String,
    private val artist: String,
    private val expectedDurationMs: Long,
    private val sourceFiles: () -> List<File>,
    private val onEncodedFraction: (Double) -> Unit,
) {
    private val available = MutableStateFlow(0L)
    private val total = MutableStateFlow<Long?>(null)
    private val finished = CompletableDeferred<Boolean>()
    @Volatile private var abandoned = false
    @Volatile private var opened = false
    private var pipe: String? = null
    private var sessionId: Long? = null
    private var feeder: Job? = null

    fun start(scope: CoroutineScope) {
        val path = FFmpegKitConfig.registerNewFFmpegPipe(context)
        pipe = path
        output.delete()
        val session = FFmpegKit.executeWithArgumentsAsync(
            mp3EncodeArguments(path, output, title, artist),
            { done ->
                val success = ReturnCode.isSuccess(done.returnCode)
                // A failed FFmpeg may never open the pipe; open its other end so
                // the feeder, blocked opening it for writing, gets released.
                if (!opened) runCatching { FileInputStream(path).close() }
                finished.complete(success)
            },
            null,
            { statistics ->
                if (expectedDurationMs > 0L) {
                    onEncodedFraction((statistics.time / expectedDurationMs).coerceIn(0.0, 1.0))
                }
            },
        )
        sessionId = session.sessionId
        feeder = scope.launch(Dispatchers.IO) { feed(path) }
    }

    /** The source is whole from byte 0 to [bytes]. */
    fun offer(bytes: Long) {
        // A smaller prefix means the download started over; the pipe cannot.
        if (bytes < available.value) abandon() else available.value = bytes
    }

    fun sourceComplete(bytes: Long) {
        total.value = bytes
        offer(bytes)
    }

    fun abandon() {
        if (abandoned) return
        abandoned = true
        sessionId?.let { FFmpegKit.cancel(it) }
        feeder?.cancel()
    }

    /** Whether [output] holds the whole source as MP3. */
    suspend fun await(): Boolean {
        val success = try {
            finished.await()
        } finally {
            pipe?.let { FFmpegKitConfig.closeFFmpegPipe(it) }
        }
        return success && !abandoned
    }

    private suspend fun feed(path: String) {
        try {
            FileOutputStream(path).use { stream ->
                opened = true
                val buffer = ByteArray(256 * 1024)
                var position = 0L
                while (!abandoned) {
                    val ready = available.value
                    if (position < ready) {
                        val read = readAt(position, buffer, minOf(buffer.size.toLong(), ready - position).toInt())
                        if (read <= 0) throw IOException("Source audio could not be read")
                        stream.write(buffer, 0, read)
                        position += read
                        continue
                    }
                    val end = total.value
                    if (end != null && position >= end) break
                    withTimeoutOrNull(500L) { available.first { it > position } }
                }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            // FFmpeg stopped reading (it failed or was cancelled); [await] reports it.
            abandoned = true
        }
    }

    /** Reads from the partial file, or the finished one once it is renamed. */
    private fun readAt(position: Long, buffer: ByteArray, length: Int): Int {
        for (file in sourceFiles()) {
            try {
                RandomAccessFile(file, "r").use { source ->
                    source.seek(position)
                    return source.read(buffer, 0, length)
                }
            } catch (_: FileNotFoundException) {
                continue
            }
        }
        throw IOException("Source audio is missing")
    }
}

/**
 * The MP3 settings every podcast import uses: LAME at 320 kb/s CBR, the
 * highest MP3 bitrate, so the one lossy-to-lossy step loses as little as it
 * can. It cannot restore what the source's own codec already removed.
 */
internal fun mp3EncodeArguments(input: String, output: File, title: String, artist: String) = arrayOf(
    "-y", "-nostdin", "-i", input, "-map", "0:a:0", "-vn",
    "-c:a", "libmp3lame", "-b:a", "320k",
    // No "Info" header: its seek table breaks seeking, see [disableCbrSeekTable].
    "-write_xing", "0",
    "-metadata", "title=$title", "-metadata", "artist=$artist",
    "-id3v2_version", "3", output.absolutePath,
)

/**
 * Makes seeking in a constant-bitrate MP3 exact. Returns whether [mp3] changed.
 *
 * Encoders start such a file with an "Info" frame holding a seek table of 100
 * entries, each only 1/256 of the file. Android's MP3 extractor seeks by that
 * table and still reports the requested time: in a 2 h 15 min episode the
 * audio played up to 20 s away from its position, and captions with it.
 * Without the marker the extractor computes the byte from the bitrate, which
 * is exact. The frame itself stays and plays as 26 ms of silence, as before.
 *
 * Variable-bitrate files ("Xing") need their table and are left alone.
 */
internal fun disableCbrSeekTable(mp3: File): Boolean = RandomAccessFile(mp3, "rw").use { file ->
    val tag = ByteArray(10)
    if (file.length() < 64L) return false
    file.readFully(tag)
    var start = 0L
    if (tag[0] == 'I'.code.toByte() && tag[1] == 'D'.code.toByte() && tag[2] == '3'.code.toByte()) {
        // The ID3v2 size is four 7-bit bytes and excludes this 10-byte header.
        start = 10L + (6..9).fold(0L) { size, i -> (size shl 7) or (tag[i].toLong() and 0x7F) }
    }
    if (start + 64L > file.length()) return false
    val header = ByteArray(4)
    file.seek(start)
    file.readFully(header)
    val second = header[1].toInt() and 0xFF
    if (header[0] != 0xFF.toByte() || second and 0xE0 != 0xE0) return false
    val mpeg1 = second and 0x18 == 0x18
    val mono = header[3].toInt() and 0xC0 == 0xC0
    val sideInfo = if (mpeg1) (if (mono) 17 else 32) else (if (mono) 9 else 17)
    val marker = start + 4L + sideInfo
    file.seek(marker)
    file.readFully(header)
    if (!header.contentEquals("Info".toByteArray(Charsets.US_ASCII))) return false
    file.seek(marker)
    file.write(ByteArray(4))
    true
}
