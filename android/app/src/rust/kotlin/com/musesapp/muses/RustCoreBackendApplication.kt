package com.musesapp.muses

import com.musesapp.backend.LyricsRequest
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

internal fun RustCoreBackend.dispatchApplication(method: String, arguments: Any?): Any? {
    val args = arguments as? Map<*, *> ?: emptyMap<Any, Any>()
    fun string(key: String, default: String = "") = args[key] as? String ?: default
    fun lyricsRequest(fileKey: String) = LyricsRequest(
        string("spotify_id"),
        string("track_name"),
        string("artist_name"),
        mediaPath(string(fileKey)),
        (args["duration_ms"] as? Number)?.toLong() ?: 0L,
    )
    fun ids(raw: String): List<String> {
        val values = JSONArray(raw)
        return (0 until values.length()).map { values.getString(it) }
    }
    when (method) {
        "prepareRuntimeState" -> synchronized(this) {
            val directory = File(string("data_dir"))
            require(directory.isAbsolute) { "Data directory must be absolute" }
            val data = directory.canonicalPath
            check(manager == null || identity?.second == data) {
                "Runtime state directory does not match the initialized owner"
            }
            val raw = string("runtime_state")
            manager?.environment()?.use { it.setRuntimeState(raw) }
            runtimeState = data to raw
            return null
        }
        "buildFilename" -> return buildFilename(string("template"), string("metadata", "{}"))
        "sanitizeFilename" -> return sanitizeFilename(string("filename"))
        "getLogsSince" -> return synchronized(this) {
            manager?.environment()?.use { environment ->
                environment.logBuffer().use { it.since((args["index"] as? Number)?.toLong() ?: 0L) }
            } ?: """{"logs":[],"next_index":0}"""
        }
        "clearLogs" -> return synchronized(this) {
            manager?.environment()?.use { environment -> environment.logBuffer().use { it.clear() } }
            null
        }
        "setLoggingEnabled", "setAllowPrivateNetwork",
        "setNetworkCompatibilityOptions",
        "setLyricsProviders", "setLyricsFetchOptions" -> synchronized(this) {
            when (method) {
                "setLoggingEnabled" -> {
                    val enabled = args["enabled"] as? Boolean ?: false
                    manager?.environment()?.use { environment ->
                        environment.logBuffer().use { it.setEnabled(enabled) }
                    }
                    loggingEnabled = enabled
                }
                "setAllowPrivateNetwork" -> {
                    val allowed = args["allowed"] as? Boolean ?: false
                    manager?.environment()?.use { it.setAllowPrivateNetwork(allowed) }
                    allowPrivateNetwork = allowed
                }
                "setNetworkCompatibilityOptions" -> {
                    val allowed = args["allow_http"] as? Boolean ?: false
                    val insecureTls = args["insecure_tls"] as? Boolean ?: false
                    manager?.environment()?.use { it.setNetworkCompatibilityOptions(allowed, insecureTls) }
                    allowHttpFallback = allowed
                }
                "setLyricsProviders" -> {
                    val raw = string("providers_json", "[]")
                    if (manager != null) manager!!.setLyricsProvidersJson(raw) else ids(raw)
                    return """{"success":true}"""
                }
                "setLyricsFetchOptions" -> {
                    val raw = string("options_json", "{}")
                    if (manager != null) manager!!.setLyricsFetchOptionsJson(raw) else JSONObject(raw)
                    return """{"success":true}"""
                }
            }
            return null
        }
    }
    val current = owner()
    return when (method) {
        "fetchMusicBrainzTags" -> {
            val genre = try {
                current.fetchMusicBrainzGenreByIsrc(string("isrc"), null)
            } catch (_: Exception) {
                ""
            }
            val albumArtist = try {
                current.fetchMusicBrainzAlbumArtistByIsrc(
                    string("isrc"),
                    string("album_name"),
                    null,
                )
            } catch (_: Exception) {
                ""
            }
            JSONObject()
                .put("genre", genre)
                .put("album_artist", albumArtist)
                .toString()
        }
        "getTrackCacheSize" -> current.getTrackCacheSize().toInt()
        "clearTrackCache" -> {
            current.clearTrackIdCache()
            null
        }
        "setMetadataLanguage" -> {
            current.setMetadataLanguage(string("tag"))
            null
        }
        "getLyricsFromProvider" -> current.getLyricsFromProvider(
            string("provider"),
            LyricsRequest(
                string("spotify_id"),
                string("track_name"),
                string("artist_name"),
                "",
                (args["duration_ms"] as? Number)?.toLong() ?: 0L,
            ),
            null,
        )
        "getEnabledLyricsProviders" -> current.getEnabledLyricsProvidersJson()
        "cleanupConnections" -> current.environment().use { it.cleanupConnections(); null }
        "getLyricsLRC", "getLyricsLRCWithSource" -> withMediaFiles(listOf(string("file_path"))) {
            val request = lyricsRequest("file_path")
            if (method == "getLyricsLRC") it.getLyricsLrc(request, null)
            else it.getLyricsLrcWithSource(request, null)
        }
        "embedLyricsToFile" -> withMediaFiles(listOf(string("file_path"))) {
            it.embedLyricsToFile(mediaPath(string("file_path")), string("lyrics"), null)
        }
        "fetchAndSaveLyrics" -> try {
            withMediaFiles(listOf(string("audio_file_path"), string("output_path"))) {
                it.fetchAndSaveLyrics(lyricsRequest("audio_file_path"), mediaPath(string("output_path")), null)
                """{"success":true}"""
            }
        } catch (error: Exception) {
            JSONObject().put("success", false).put("error", error.message ?: "Lyrics operation failed").toString()
        }
        else -> error("Rust application method is not supported: $method")
    }
}
