package com.musesapp.muses

import android.content.Context
import android.net.Uri
import com.musesapp.backend.ExtensionManager
import com.musesapp.backend.LyricsRequest
import com.musesapp.backend.RequestLease
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.security.MessageDigest
import org.json.JSONObject

internal fun createCoreBackend(context: Context): CoreBackend = RustCoreBackend.initialize(context)

internal suspend fun MainActivity.dispatchBackendApplication(call: MethodCall, result: MethodChannel.Result): Boolean {
    if (call.method == "cancelNativeDataJob") {
        val args = call.arguments as? Map<*, *>
        NativeDataJobs.cancel(args?.get("request_id") as? String ?: "")
        result.success(null)
        return true
    }
    val jobId = if (call.method == "runNativeDataJob") {
        (call.arguments as? Map<*, *>)?.get("request_id") as? String
            ?: error("Missing data job ID")
    } else null
    val jobLease = jobId?.let { NativeDataJobs.acquire(it) }
    val response = try {
        withContext(Dispatchers.IO) {
            when (call.method) {
                "runNativeDataJob" -> runNativeDataJobPlatform(call.arguments, checkNotNull(jobLease))
                "getLyricsLRC", "getLyricsLRCWithSource", "fetchAndSaveLyrics" -> {
                    val arguments = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    readLyricsRequestWithSafCopy(
                        call.method,
                        arguments,
                        copyToTemp = { copyUriToTemp(coreBackend, Uri.parse(it))?.let(::File) },
                        read = { request ->
                            coreBackend.invokeApplication(call.method, request)
                        },
                    ) ?: when (call.method) {
                        "getLyricsLRC" -> ""
                        "fetchAndSaveLyrics" -> """{"success":false,"error":"Failed to access the audio document"}"""
                        else -> """{"lyrics":"","source":"","sync_type":"","instrumental":false}"""
                    }
                }
                else -> coreBackend.invokeApplication(call.method, call.arguments)
            }
        }
    } finally {
        if (jobLease != null) NativeDataJobs.release(checkNotNull(jobId), jobLease)
    }
    result.success(response)
    return true
}

internal object RustCoreBackend : CoreBackend {
    override val implementation = "rust"
    private lateinit var workspace: NativeMediaWorkspace
    internal var manager: ExtensionManager? = null
    internal var identity: Triple<String, String, List<Byte>>? = null
    internal var loggingEnabled = false
    internal var allowPrivateNetwork = false
    internal var allowHttpFallback = false
    internal var runtimeState: Pair<String, String>? = null
    private var libraryCoverScope: AutoCloseable? = null
    @Volatile private var libraryCoverDirectory: File? = null

    @Synchronized
    fun initialize(context: Context): RustCoreBackend {
        if (!::workspace.isInitialized) {
            workspace = NativeMediaWorkspace(context.applicationContext.noBackupFilesDir)
        }
        if (libraryCoverDirectory == null) {
            val defaultDir = File(context.applicationContext.filesDir, "library_covers")
            defaultDir.mkdirs()
            libraryCoverDirectory = defaultDir
        }
        return this
    }

    @Synchronized
    internal fun owner(): ExtensionManager {
        return checkNotNull(manager) { "Rust backend is not initialized" }
    }

    private fun directoryAliases(value: String, sources: String, data: String): List<String> {
        require(File(value).isAbsolute) { "Output directories must be absolute" }
        val path = File(value).canonicalPath
        require(path != "/" && listOf(sources, data).none {
            path == it || path.startsWith("$it/") || it.startsWith("$path/")
        }) { "Output directory overlaps app storage" }
        return listOf(path, File(value).absolutePath).distinct()
    }

    @Synchronized
    private fun openDirectoryScope(path: String): AutoCloseable {
        val current = owner()
        val storage = checkNotNull(identity)
        val scope = current.environment().use {
            it.grantDownloadDirectories(directoryAliases(path, storage.first, storage.second))
        }
        return object : AutoCloseable {
            private var released = false

            @Synchronized
            override fun close() {
                if (released) return
                released = true
                try { scope.release() } finally { scope.close() }
            }
        }
    }

    internal fun runDataJob(request: JSONObject, bytes: ByteArray, lease: RequestLease): String {
        if (request.optString("operation") != "library_scan_incremental") {
            return com.musesapp.backend.runNativeDataJob(request.toString(), bytes, lease)
        }
        val folder = request.getString("folder_path")
        return withLibraryDirectories(listOf(folder)) { current ->
            val snapshot = request.optString("snapshot_path")
            val staged = if (snapshot.isEmpty()) null else workspace.createTemporaryFile("library_snapshot_", ".tsv")
            try {
                if (staged != null) {
                    File(snapshot).copyTo(staged, overwrite = true)
                    request.put("snapshot_path", staged.canonicalPath)
                }
                current.runNativeDataJob(request.toString(), bytes, lease)
            } finally { staged?.delete() }
        }
    }

    @Synchronized
    internal fun initializeOwner(arguments: Map<*, *>) {
        val sourcePath = File(arguments["extensions_dir"] as String)
        val dataPath = File(arguments["data_dir"] as String)
        require(sourcePath.isAbsolute && dataPath.isAbsolute) { "Extension storage directories must be absolute" }
        val sources = sourcePath.canonicalPath
        val data = dataPath.canonicalPath
        val key = arguments["master_key"] as String
        val requested = Triple(
            sources,
            data,
            MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).toList(),
        )
        val files = workspace.ensureDirectory()
        val rawDirectories = arguments["allowed_directories"]
        require(rawDirectories == null || rawDirectories is List<*>) { "Invalid output directories" }
        val allowedDirectories = listOf(files.canonicalPath, files.absolutePath) +
            @Suppress("USELESS_CAST")
            (rawDirectories as? List<*>).orEmpty().flatMap { value ->
                require(value is String) { "Output directories must be strings" }
                directoryAliases(value, sources, data)
            }
        if (manager != null) {
            check(identity == requested) { "Rust backend is already initialized with different storage" }
            manager!!.environment().use { it.setAllowedDownloadDirectories(allowedDirectories.distinct()) }
            return
        }
        val preparedRuntime = runtimeState
        require(preparedRuntime == null || preparedRuntime.first == data) {
            "Runtime state directory does not match the initialized owner"
        }
        val created = ExtensionManager.withLyricsSettings(
            sources,
            data,
            key,
            BuildConfig.VERSION_NAME,
            30_000uL,
            arguments["lyrics_providers_json"] as? String ?: "[]",
            arguments["lyrics_options_json"] as? String ?: "{}",
        )
        try {
            created.environment().use { environment ->
                environment.setAllowedDownloadDirectories(allowedDirectories.distinct())
                environment.setAllowPrivateNetwork(allowPrivateNetwork)
                environment.setNetworkCompatibilityOptions(allowHttpFallback, false)
                environment.logBuffer().use { it.setEnabled(loggingEnabled) }
                preparedRuntime?.let { environment.setRuntimeState(it.second) }
            }
        } catch (error: Exception) {
            created.shutdown()
            created.close()
            throw error
        }
        identity = requested
        manager = created
    }

    @Synchronized
    internal fun shutdownOwner() {
        manager?.let {
            it.shutdown()
            it.close()
        }
        manager = null
        libraryCoverScope?.close()
        libraryCoverScope = null
        libraryCoverDirectory = null
        identity = null
        runtimeState = null
    }

    override fun fileMetadataImplementation(path: String): String = "rust"

    override fun readFileMetadata(path: String, hint: String): String =
        com.musesapp.backend.readFileMetadata(path, hint, null)

    override fun checkHiResAuthenticity(path: String, optionsJson: String): String =
        com.musesapp.backend.checkHiresAuthenticity(path, optionsJson, null)

    override fun readAudioMetadata(path: String, hint: String, cacheKey: String): String {
        if (path.startsWith("/proc/self/fd/") && path.removePrefix("/proc/self/fd/").toIntOrNull() != null) {
            return readAudioMetadataObject(path, hint, cacheKey).toString()
        }
        if (synchronized(this) { manager } == null) {
            val file = File(path)
            return android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                readAudioMetadataObject(
                    "/proc/self/fd/${pfd.fd}",
                    hint.ifBlank { file.name },
                    cacheKey.ifBlank { "${file.canonicalPath}|${file.lastModified()}" },
                ).toString()
            }
        }
        return withMediaFiles(listOf(path)) {
            it.readAudioMetadata(File(path).canonicalPath, hint, cacheKey, null)
        }
    }

    override fun readAudioMetadataObject(path: String, hint: String, cacheKey: String): JSONObject {
        val descriptor = path.removePrefix("/proc/self/fd/").toIntOrNull()
        if (path.startsWith("/proc/self/fd/") && descriptor != null) {
            val directory = libraryCoverDirectory
            // Never key artwork by the descriptor number: Android reuses it.
            val key = cacheKey.trim().takeIf { it.isNotEmpty() }
            val slot = if (directory != null && key != null) {
                com.musesapp.backend.libraryCoverSlot(directory.path, key)
            } else null
            val cached = slot?.cached?.let { File(it) }?.takeIf { it.length() > 0 }
            val result = com.musesapp.backend.readLibraryMetadataFromDescriptor(
                descriptor, hint, java.time.Instant.now().toString(),
                slot != null && cached == null, null,
            )
            val metadata = JSONObject(result.metadataJson)
            var cover = cached
            if (directory != null && slot != null) {
                try {
                    cover = AndroidLibraryCovers.cache(directory, cached, result.coverBytes, result.coverMime)
                } catch (error: Exception) {
                    android.util.Log.w("Muses", "Could not cache document artwork", error)
                }
            }
            cover?.let { metadata.put("coverPath", it.path) }
            return metadata
        }
        return JSONObject(readAudioMetadata(path, hint, cacheKey))
    }

    override fun cacheLibraryFolderCover(path: String): String? {
        val directory = libraryCoverDirectory ?: return null
        val descriptor = path.removePrefix("/proc/self/fd/").toIntOrNull()
        require(path.startsWith("/proc/self/fd/") && descriptor != null) {
            "Folder images are read from an open descriptor"
        }
        val thumbnail = com.musesapp.backend.libraryThumbnailFromDescriptor(descriptor, null)
        return AndroidLibraryCovers.cache(directory, null, thumbnail, "")?.path
    }

    // Native callers have already selected/resolved these files through app or
    // SAF access. Retain only their parent directories for this operation.
    internal fun <T> withMediaFiles(paths: List<String>, block: (ExtensionManager) -> T): T =
        withLibraryDirectories(paths.filter { it.isNotBlank() }.map { path ->
            require(File(path).isAbsolute) { "Media paths must be absolute" }
            File(path).absoluteFile.parent!!
        }.distinct(), block)

    private fun <T> withLibraryDirectories(paths: List<String>, block: (ExtensionManager) -> T): T {
        val (current, scope) = synchronized(this) {
            val current = owner()
            val storage = checkNotNull(identity)
            val aliases = paths.flatMap { directoryAliases(it, storage.first, storage.second) }.distinct()
            current to current.environment().use { it.grantDownloadDirectories(aliases) }
        }
        return scope.use {
            try { block(current) } finally { it.release() }
        }
    }

    @Synchronized
    override fun setLibraryCoverCacheDirectory(path: String) {
        require(path.isEmpty() || File(path).isAbsolute) { "Library cover directory must be absolute" }
        val directory = if (path.isEmpty()) null else File(path).canonicalFile
        if (directory != null) check(directory.mkdirs() || directory.isDirectory)
        libraryCoverDirectory = directory
        manager?.let { current ->
            val next = directory?.let { openDirectoryScope(it.path) }
            try { current.setLibraryCoverCacheDirectory(directory?.path.orEmpty()) }
            catch (error: Exception) { next?.close(); throw error }
            libraryCoverScope?.close()
            libraryCoverScope = next
        }
    }

    override fun scanLibraryFolderToNdjsonFile(folder: String, output: String): Long {
        if (synchronized(this) { manager } == null) {
            return scanFilesystemToNdjsonStandalone(folder, output)
        }
        return withLibraryDirectories(listOf(folder)) { current ->
            require(File(output).isAbsolute && File(output).extension.equals("ndjson", ignoreCase = true)) {
                "Library scan output must be an absolute NDJSON path"
            }
            val staged = workspace.createTemporaryFile("library_scan_", ".ndjson")
            try {
                val count = current.scanLibraryFolderToNdjsonFile(File(folder).canonicalPath, staged.canonicalPath, null)
                check(staged.renameTo(File(output))) { "Failed to publish library scan output" }
                count.toLong()
            } finally { staged.delete() }
        }
    }

    override fun scanLibraryFolderIncremental(folder: String, existing: String): String {
        if (synchronized(this) { manager } == null) {
            return scanFilesystemIncrementalStandalone(folder, existing)
        }
        return withLibraryDirectories(listOf(folder)) {
            it.scanLibraryFolderIncremental(File(folder).canonicalPath, existing, null)
        }
    }

    @Volatile private var standaloneScanCancelled = false
    @Volatile private var standaloneScanTotal = 0
    @Volatile private var standaloneScanDone = 0
    @Volatile private var standaloneScanCurrent = ""

    private val supportedAudioExtensions = setOf(
        "mp3", "flac", "wav", "aac", "m4a", "mp4", "ogg", "opus",
        "alac", "wma", "aiff", "aif", "wv", "dsf", "dff", "ape", "mpc", "caf",
    )

    private val preferredCoverNames = listOf(
        "cover.jpg", "cover.jpeg", "cover.png", "cover.webp",
        "folder.jpg", "folder.jpeg", "folder.png", "folder.webp",
        "front.jpg", "front.jpeg", "front.png",
        "album.jpg", "album.jpeg", "album.png",
        "artwork.jpg", "artwork.jpeg", "artwork.png",
    )

    private fun findFolderCoverFile(dir: File): File? {
        val children = dir.listFiles() ?: return null
        val byLower = children.filter { it.isFile }.associateBy { it.name.lowercase() }
        for (name in preferredCoverNames) {
            byLower[name]?.let { return it }
        }
        return null
    }

    private fun scanFilesystemAudioFiles(root: File): List<File> {
        val result = mutableListOf<File>()
        if (!root.exists() || !root.isDirectory) return result
        root.walkTopDown().forEach { f ->
            if (f.isFile && f.extension.lowercase() in supportedAudioExtensions && !f.name.contains(".partial.")) {
                result.add(f)
            }
        }
        return result
    }

    private fun readStandaloneTrackRow(file: File, folderCoverCache: MutableMap<String, String?>): JSONObject? {
        return try {
            val canonical = file.canonicalPath
            val modSec = file.lastModified() / 1000L
            val row = android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                readAudioMetadataObject(
                    "/proc/self/fd/${pfd.fd}",
                    file.name,
                    "$canonical|$modSec",
                )
            }
            row.put("filePath", canonical)
            row.put("fileSize", file.length())
            row.put("fileModTime", modSec)
            if (row.optString("trackName", "").isBlank()) {
                row.put("trackName", file.nameWithoutExtension)
            }
            if (row.optString("artistName", "").isBlank()) {
                row.put("artistName", "Unknown Artist")
            }
            if (row.optString("albumName", "").isBlank()) {
                row.put("albumName", "Unknown Album")
            }
            if (row.optString("coverPath", "").isBlank()) {
                val parent = file.parentFile
                if (parent != null) {
                    val coverPath = folderCoverCache.getOrPut(parent.canonicalPath) {
                        val coverFile = findFolderCoverFile(parent)
                        if (coverFile != null) {
                            try {
                                android.os.ParcelFileDescriptor.open(coverFile, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                                    cacheLibraryFolderCover("/proc/self/fd/${pfd.fd}")
                                }
                            } catch (_: Exception) { null }
                        } else null
                    }
                    if (!coverPath.isNullOrBlank()) {
                        row.put("coverPath", coverPath)
                    }
                }
            }
            row
        } catch (e: Exception) {
            android.util.Log.w("Muses", "Failed to scan ${file.path}: ${e.message}")
            null
        }
    }

    private fun scanFilesystemToNdjsonStandalone(folder: String, output: String): Long {
        standaloneScanCancelled = false
        val files = scanFilesystemAudioFiles(File(folder))
        standaloneScanTotal = files.size
        standaloneScanDone = 0
        val folderCovers = mutableMapOf<String, String?>()
        var count = 0L
        File(output).bufferedWriter().use { writer ->
            for (file in files) {
                if (standaloneScanCancelled) break
                standaloneScanCurrent = file.name
                val row = readStandaloneTrackRow(file, folderCovers)
                if (row != null) {
                    writer.write(row.toString())
                    writer.newLine()
                    count++
                }
                standaloneScanDone++
            }
        }
        return count
    }

    private fun scanFilesystemIncrementalStandalone(folder: String, existingJson: String): String {
        standaloneScanCancelled = false
        val existingMap = mutableMapOf<String, Long>()
        if (existingJson.isNotBlank()) {
            val obj = JSONObject(existingJson)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                existingMap[k] = obj.optLong(k, 0L)
            }
        }
        val files = scanFilesystemAudioFiles(File(folder))
        val foundPaths = HashSet<String>(files.size)
        val updated = org.json.JSONArray()
        val folderCovers = mutableMapOf<String, String?>()
        var skippedCount = 0
        standaloneScanTotal = files.size
        standaloneScanDone = 0
        for (file in files) {
            if (standaloneScanCancelled) break
            val canonical = file.canonicalPath
            foundPaths.add(canonical)
            val modSec = file.lastModified() / 1000L
            val prevMod = existingMap[canonical]
            if (prevMod != null && prevMod == modSec) {
                skippedCount++
                standaloneScanDone++
                continue
            }
            standaloneScanCurrent = file.name
            val row = readStandaloneTrackRow(file, folderCovers)
            if (row != null) updated.put(row)
            standaloneScanDone++
        }
        val deleted = org.json.JSONArray()
        for (oldPath in existingMap.keys) {
            if (oldPath !in foundPaths) deleted.put(oldPath)
        }
        return JSONObject()
            .put("updated", updated)
            .put("deleted", deleted)
            .put("skippedCount", skippedCount)
            .put("totalFiles", files.size)
            .toString()
    }

    override fun getLibraryScanProgress(): String =
        synchronized(this) { manager }?.getLibraryScanProgress() ?: JSONObject()
            .put("total_files", standaloneScanTotal)
            .put("scanned_files", standaloneScanDone)
            .put("current_file", standaloneScanCurrent)
            .put("progress_pct", if (standaloneScanTotal > 0) standaloneScanDone * 100.0 / standaloneScanTotal else 100.0)
            .put("is_complete", standaloneScanDone >= standaloneScanTotal)
            .toString()

    override fun cancelLibraryScan() {
        standaloneScanCancelled = true
        synchronized(this) { manager }?.cancelLibraryScan()
    }

    override fun pauseLibraryScan() { synchronized(this) { manager }?.pauseLibraryScan() }

    override fun resumeLibraryScan() { synchronized(this) { manager }?.resumeLibraryScan() }

    override fun parseCueSheet(path: String, audioDirectory: String): String {
        val cue = File(path).canonicalFile
        val audio = if (audioDirectory.isEmpty()) cue.parentFile!! else File(audioDirectory).canonicalFile
        return withLibraryDirectories(listOf(cue.parent, audio.path)) {
            it.parseCueFileJson(cue.path, audio.path, null)
        }
    }

    override fun parseCueSheetWithResolvedAudio(path: String, audioPath: String): String {
        val cue = File(path).canonicalFile
        return withLibraryDirectories(listOf(cue.parent ?: "")) {
            it.parseCueFileJsonWithResolvedAudio(cue.path, audioPath, null)
        }
    }

    override fun scanCueForLibraryWithResolvedAudio(path: String, audioPath: String, audioName: String, virtualPrefix: String, modTime: Long, cacheKey: String): String {
        val cue = File(path).canonicalFile
        fun scan(descriptor: Int): String {
            // Artwork remains optional, as in the filesystem CUE scanner.
            // A cover extraction failure must not discard valid CUE rows.
            val coverPath = try {
                readAudioMetadataObject("/proc/self/fd/$descriptor", audioName, cacheKey).optString("coverPath", "")
            } catch (error: Exception) {
                if (error is java.util.concurrent.CancellationException) throw error
                android.util.Log.w("Muses", "Could not read CUE artwork", error)
                ""
            }
            return withLibraryDirectories(listOf(requireNotNull(cue.parent))) {
                it.scanCueFileForLibraryFromDescriptor(
                    cue.path, descriptor, audioName, virtualPrefix, modTime,
                    coverPath, java.time.Instant.now().toString(), null,
                )
            }
        }
        val descriptor = audioPath.removePrefix("/proc/self/fd/").toIntOrNull()
        if (audioPath.startsWith("/proc/self/fd/") && descriptor != null) return scan(descriptor)
        return android.os.ParcelFileDescriptor.open(File(audioPath), android.os.ParcelFileDescriptor.MODE_READ_ONLY).use {
            scan(it.fd)
        }
    }

    override fun editFileMetadata(path: String, metadataJson: String): String {
        val cover = if (metadataJson.trim() == "null") "" else JSONObject(metadataJson).optString("cover_path", "")
        return withMediaFiles(listOf(path, cover)) {
            it.editFileMetadata(File(path).canonicalPath, metadataJson, null)
        }
    }

    internal fun mediaPath(path: String): String = if (path.isEmpty()) "" else File(path).canonicalPath

    override fun reEnrichFile(requestJson: String): String {
        val request = JSONObject(requestJson)
        val path = request.opt("file_path") as? String
        if (!request.optBoolean("preview_only", false) && path?.startsWith("/") == true) {
            request.put("file_path", mediaPath(path))
        }
        return if (!request.optBoolean("preview_only", false) && !path.isNullOrBlank()) {
            withMediaFiles(listOf(path)) { it.reenrichFile(request.toString(), null) }
        } else owner().reenrichFile(request.toString(), null)
    }

    override fun rewriteSplitArtistTags(path: String, artist: String, albumArtist: String): String =
        withMediaFiles(listOf(path)) { it.rewriteSplitArtistTags(mediaPath(path), artist, albumArtist, null) }

    override fun extractCoverToFile(audioPath: String, outputPath: String, hint: String) {
        val descriptor = if (audioPath.startsWith("/proc/self/fd/")) {
            audioPath.removePrefix("/proc/self/fd/").toIntOrNull()
        } else null
        if (descriptor != null) {
            extractCoverFromFd(descriptor, outputPath, hint)
            return
        }
        if (synchronized(this) { manager } == null) {
            val file = File(audioPath)
            android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                extractCoverFromFd(pfd.fd, outputPath, hint.ifBlank { file.name })
            }
            return
        }
        withMediaFiles(listOf(audioPath, outputPath)) {
            it.extractCoverToFile(mediaPath(audioPath), mediaPath(outputPath), null)
        }
    }

    private fun extractCoverFromFd(descriptor: Int, outputPath: String, hint: String) {
        val artwork = com.musesapp.backend.extractCoverFromDescriptor(
            descriptor, hint, null,
        )
        check(artwork.isNotEmpty()) { "No embedded artwork" }
        val output = File(outputPath)
        val staged = File.createTempFile("cover_", ".tmp", output.parentFile)
        try {
            staged.writeBytes(artwork)
            check(staged.renameTo(output)) { "Could not publish artwork" }
        } finally { staged.delete() }
    }

    override fun writeM4aFreeformTags(path: String, metadataJson: String): String =
        withMediaFiles(listOf(path)) { it.writeM4aFreeformTags(mediaPath(path), metadataJson, null) }

    override fun ensureAc4Config(path: String, reference: String): String =
        owner().ensureAc4Config(mediaPath(path), mediaPath(reference), null)

    override fun writeAc4Metadata(path: String, metadataJson: String, coverPath: String): String =
        owner().writeAc4Metadata(mediaPath(path), metadataJson, mediaPath(coverPath), null)

    override fun getLyricsLrc(
        spotifyId: String,
        trackName: String,
        artistName: String,
        filePath: String,
        durationMs: Long,
    ): String = owner().getLyricsLrc(
        LyricsRequest(spotifyId, trackName, artistName, filePath, durationMs),
        null,
    )

    override fun downloadCoverToFileSized(
        url: String,
        outputPath: String,
        maxDimension: Long,
    ) = owner().downloadCoverToFileSized(
        url,
        File(outputPath).canonicalPath,
        maxDimension,
        null,
    )

    override fun releaseIdleResources() {
        synchronized(this) { manager }?.releaseMemory(false)
    }

    override fun releaseMemoryUnderPressure() {
        synchronized(this) { manager }?.releaseMemory(true)
    }

    override fun createTemporaryMediaFile(
        context: Context,
        prefix: String,
        suffix: String,
    ): File {
        return workspace.createTemporaryFile(prefix, suffix)
    }

    override fun invokeApplication(method: String, arguments: Any?): Any? = dispatchApplication(method, arguments)

    override fun buildFilename(template: String, metadataJson: String): String =
        com.musesapp.backend.buildFilename(template, metadataJson)

    override fun sanitizeFilename(filename: String): String =
        com.musesapp.backend.sanitizeFilename(filename)
}
