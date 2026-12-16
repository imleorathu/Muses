package com.musesapp.muses

import android.content.Context
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

internal suspend fun MainActivity.handleRewriteSplitArtistTags(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val artist = call.argument<String>("artist") ?: ""
    val albumArtist = call.argument<String>("album_artist") ?: ""
    val response = withContext(Dispatchers.IO) {
        if (filePath.startsWith("content://")) {
            val uri = Uri.parse(filePath)
            val tempPath = copyUriToTemp(coreBackend, uri, ".flac")
                ?: return@withContext errorJson("Failed to copy SAF file to temp")
            try {
                val raw = coreBackend.rewriteSplitArtistTags(tempPath, artist, albumArtist)
                val obj = JSONObject(raw)
                if (!obj.optBoolean("success", false)) {
                    return@withContext raw
                }

                if (!writeUriFromPath(uri, tempPath)) {
                    return@withContext errorJson("Failed to write rewritten tags back to SAF file")
                }

                obj.put("file_path", filePath)
                obj.toString()
            } catch (e: Exception) {
                errorJson("Failed to rewrite split artist tags in SAF file: ${e.message}")
            } finally {
                try {
                    File(tempPath).delete()
                } catch (_: Exception) {}
            }
        } else {
            coreBackend.rewriteSplitArtistTags(filePath, artist, albumArtist)
        }
    }
    result.success(response)
}

internal suspend fun Context.handleReadFileMetadata(
    call: MethodCall,
    result: MethodChannel.Result,
    coreBackend: CoreBackend,
) {
    val filePath = call.argument<String>("file_path") ?: ""
    val displayName = call.argument<String>("display_name") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            if (filePath.startsWith("content://")) {
                readCompleteMetadataFromUri(coreBackend, Uri.parse(filePath), displayName)
                    ?.toString() ?: errorJson("Failed to read SAF metadata")
            } else {
                coreBackend.readFileMetadata(filePath, displayName)
            }
        } catch (e: Exception) {
            errorJson(e.message ?: "Failed to read metadata")
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleCheckHiResAuthenticity(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val optionsJson = call.argument<String>("options_json") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            if (filePath.startsWith("content://")) {
                checkHiResAuthenticityFromUri(coreBackend, Uri.parse(filePath), optionsJson)
                    ?.toString()
                    ?: errorJson("Failed to read SAF audio file")
            } else {
                coreBackend.checkHiResAuthenticity(filePath, optionsJson)
            }
        } catch (e: Exception) {
            errorJson(e.message ?: "Hi-Res check failed")
        }
    }
    result.success(response)
}

internal fun MainActivity.checkSafWriteAccess(uriString: String): JSONObject {
    val result = JSONObject()
    if (!uriString.startsWith("content://")) {
        val file = File(uriString)
        result.put("has_read", file.canRead())
        result.put("has_write", file.canWrite())
        result.put("exists", file.exists())
        result.put("needs_regrant", !file.canWrite())
        return result
    }
    return try {
        val uri = Uri.parse(uriString)
        val persisted = contentResolver.persistedUriPermissions
        val matchedGrant = persisted.firstOrNull { perm ->
            perm.uri == uri || uriString.startsWith(perm.uri.toString())
        }
        val doc = androidx.documentfile.provider.DocumentFile.fromSingleUri(this, uri)
            ?: androidx.documentfile.provider.DocumentFile.fromTreeUri(this, uri)
        val exists = doc?.exists() == true
        val canRead = (matchedGrant?.isReadPermission == true) || (doc?.canRead() == true)
        val canWrite = (matchedGrant?.isWritePermission == true) || (doc?.canWrite() == true)
        result.put("has_read", canRead)
        result.put("has_write", canWrite && exists)
        result.put("exists", exists)
        result.put("needs_regrant", !(canWrite && exists))
        if (matchedGrant != null) {
            result.put("tree_uri", matchedGrant.uri.toString())
        }
        result
    } catch (e: Exception) {
        result.put("has_read", false)
        result.put("has_write", false)
        result.put("exists", false)
        result.put("needs_regrant", true)
        result.put("error", e.message ?: "SAF permission check failed")
        result
    }
}

internal suspend fun MainActivity.handleCheckSafWritePermission(
    call: MethodCall,
    result: MethodChannel.Result,
) {
    val uriString = call.argument<String>("uri") ?: ""
    val response = withContext(Dispatchers.IO) { checkSafWriteAccess(uriString).toString() }
    result.success(response)
}

internal suspend fun MainActivity.handleScanMediaFile(
    call: MethodCall,
    result: MethodChannel.Result,
) {
    val filePath = call.argument<String>("file_path") ?: ""
    withContext(Dispatchers.IO) {
        if (filePath.isNotBlank() && !filePath.startsWith("content://")) {
            try {
                android.media.MediaScannerConnection.scanFile(
                    this@handleScanMediaFile,
                    arrayOf(filePath),
                    null,
                    null,
                )
            } catch (_: Exception) {}
        }
    }
    result.success(true)
}

internal fun MainActivity.resolveSafUriForLocalPath(localPath: String): Uri? {
    val normalized = localPath.trim()
    val prefix = "/storage/emulated/0/"
    if (!normalized.startsWith(prefix)) return null
    val relPath = normalized.removePrefix(prefix)
    for (perm in contentResolver.persistedUriPermissions) {
        if (!perm.isWritePermission) continue
        val treeUri = perm.uri
        val treeDocId = try {
            android.provider.DocumentsContract.getTreeDocumentId(treeUri)
        } catch (_: Exception) {
            null
        } ?: continue
        if (!treeDocId.startsWith("primary:")) continue
        val treeRel = treeDocId.removePrefix("primary:").trim('/')
        if (treeRel.isEmpty() || relPath == treeRel || relPath.startsWith("$treeRel/")) {
            val subRel = if (treeRel.isEmpty()) relPath else relPath.removePrefix("$treeRel/")
            var doc = DocumentFile.fromTreeUri(this, treeUri) ?: continue
            var found = true
            for (segment in subRel.split('/').filter { it.isNotEmpty() }) {
                val next = doc.findFile(segment)
                if (next == null) {
                    found = false
                    break
                }
                doc = next
            }
            if (found && doc.isFile && doc.canWrite()) {
                return doc.uri
            }
        }
    }
    return null
}

internal suspend fun MainActivity.handleEditFileMetadata(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val metadataJson = call.argument<String>("metadata_json") ?: "{}"
    val response = withContext(Dispatchers.IO) {
        try {
            if (filePath.startsWith("content://")) {
                val access = checkSafWriteAccess(filePath)
                if (!access.optBoolean("has_write", false)) {
                    return@withContext """{"error":"Folder write permission is required to update tags.","error_code":"saf_write_permission_required"}"""
                }
                val uri = Uri.parse(filePath)
                val tempPath = copyUriToTemp(coreBackend, uri)
                    ?: return@withContext """{"error":"Failed to copy SAF file to temp"}"""
                try {
                    val raw = try {
                        coreBackend.editFileMetadata(tempPath, metadataJson)
                    } catch (e: Exception) {
                        android.util.Log.w(
                            "Muses",
                            "Native editFileMetadata unavailable for SAF, falling back to FFmpeg: ${e.message}",
                        )
                        JSONObject()
                            .put("method", "ffmpeg")
                            .put("temp_path", tempPath)
                            .put("saf_uri", filePath)
                            .toString()
                    }
                    val obj = JSONObject(raw)
                    val method = obj.optString("method", "")
                    if (method == "ffmpeg") {
                        // MP3/Opus/M4A/FLAC: Dart runs FFmpeg on temp file, then calls writeTempToSaf
                        obj.put("temp_path", tempPath)
                        obj.put("saf_uri", filePath)
                        return@withContext obj.toString()
                        // Note: temp file NOT deleted here - Dart will clean up after FFmpeg + writeTempToSaf
                    }
                    if (!writeUriFromPath(uri, tempPath)) {
                        try { File(tempPath).delete() } catch (_: Exception) {}
                        return@withContext """{"error":"Failed to write metadata back to SAF file","error_code":"saf_write_permission_required"}"""
                    }
                    // Verify the written SAF document is still readable and non-empty.
                    val verifiedDoc = androidx.documentfile.provider.DocumentFile.fromSingleUri(this@handleEditFileMetadata, uri)
                    if (verifiedDoc != null && (!verifiedDoc.exists() || verifiedDoc.length() <= 0L)) {
                        try { File(tempPath).delete() } catch (_: Exception) {}
                        return@withContext """{"error":"SAF metadata write verification failed"}"""
                    }
                    try { File(tempPath).delete() } catch (_: Exception) {}
                    raw
                } catch (e: Exception) {
                    try { File(tempPath).delete() } catch (_: Exception) {}
                    throw e
                }
            } else {
                val directFile = File(filePath)
                if (directFile.exists() && !directFile.canWrite()) {
                    val safFallbackUri = resolveSafUriForLocalPath(filePath)
                    if (safFallbackUri != null) {
                        val tempPath = copyUriToTemp(coreBackend, safFallbackUri)
                            ?: return@withContext """{"error":"Failed to copy local file via SAF to temp"}"""
                        return@withContext JSONObject()
                            .put("method", "ffmpeg")
                            .put("temp_path", tempPath)
                            .put("saf_uri", safFallbackUri.toString())
                            .put("local_path", filePath)
                            .toString()
                    }
                    return@withContext """{"error":"Folder write permission is required to rewrite this local music file.","error_code":"saf_write_permission_required"}"""
                }
                val raw = try {
                    coreBackend.editFileMetadata(filePath, metadataJson)
                } catch (e: Exception) {
                    android.util.Log.w(
                        "Muses",
                        "Native editFileMetadata unavailable, falling back to FFmpeg: ${e.message}",
                    )
                    """{"method":"ffmpeg"}"""
                }
                try {
                    val obj = JSONObject(raw)
                    if (obj.optString("error").isEmpty() && obj.optString("method") != "ffmpeg") {
                        android.media.MediaScannerConnection.scanFile(
                            this@handleEditFileMetadata,
                            arrayOf(filePath),
                            null,
                            null,
                        )
                    }
                } catch (_: Exception) {}
                raw
            }
        } catch (e: Exception) {
            android.util.Log.e("Muses", "editFileMetadata failed: ${e.message}", e)
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleWriteM4AFreeformTags(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val metadataJson = call.argument<String>("metadata_json") ?: "{}"
    val response = withContext(Dispatchers.IO) {
        try {
            coreBackend.writeM4aFreeformTags(filePath, metadataJson)
        } catch (e: Exception) {
            android.util.Log.e("Muses", "writeM4AFreeformTags failed: ${e.message}", e)
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleEnsureAC4Config(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val sourcePath = call.argument<String>("source_path") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            coreBackend.ensureAc4Config(filePath, sourcePath)
        } catch (e: Exception) {
            android.util.Log.e("Muses", "ensureAC4Config failed: ${e.message}", e)
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleWriteAC4Metadata(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val metadataJson = call.argument<String>("metadata_json") ?: "{}"
    val coverPath = call.argument<String>("cover_path") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            coreBackend.writeAc4Metadata(filePath, metadataJson, coverPath)
        } catch (e: Exception) {
            android.util.Log.e("Muses", "writeAC4Metadata failed: ${e.message}", e)
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleDownloadCoverToFile(call: MethodCall, result: MethodChannel.Result) {
    val coverUrl = call.argument<String>("cover_url") ?: ""
    val outputPath = call.argument<String>("output_path") ?: ""
    val maxDimension = call.argument<Number>("max_dimension")
        ?.toLong()
        ?.coerceAtLeast(0L)
        ?: 0L
    val response = withContext(Dispatchers.IO) {
        var temporaryCover: File? = null
        try {
            val destination = if (outputPath.isBlank()) {
                coreBackend.createTemporaryMediaFile(
                    this@handleDownloadCoverToFile,
                    "cover_",
                    ".jpg",
                ).also { temporaryCover = it }.absolutePath
            } else {
                outputPath
            }
            coreBackend.downloadCoverToFileSized(
                coverUrl,
                destination,
                maxDimension
            )
            JSONObject()
                .put("success", true)
                .put("file_path", destination)
                .toString()
        } catch (e: Exception) {
            temporaryCover?.delete()
            """{"success":false,"error":"${e.message?.replace("\"", "'")}"}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleExtractCoverToFile(call: MethodCall, result: MethodChannel.Result) {
    val audioPath = call.argument<String>("audio_path") ?: ""
    val outputPath = call.argument<String>("output_path") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            if (audioPath.startsWith("content://")) {
                extractCoverFromUri(coreBackend, Uri.parse(audioPath), outputPath)
                """{"success":true}"""
            } else {
                coreBackend.extractCoverToFile(audioPath, outputPath)
                """{"success":true}"""
            }
        } catch (e: Exception) {
            """{"success":false,"error":"${e.message?.replace("\"", "'")}"}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleReEnrichFile(call: MethodCall, result: MethodChannel.Result) {
    val requestJson = call.argument<String>("request_json") ?: "{}"
    val response = withContext(Dispatchers.IO) {
        try {
            val reqObj = JSONObject(requestJson)
            val filePath = reqObj.optString("file_path", "")

            // Preview only resolves online metadata; it does not need
            // a full SAF document copy and never writes the source.
            if (filePath.startsWith("content://") && !reqObj.optBoolean("preview_only", false)) {
                val uri = Uri.parse(filePath)
                val tempPath = copyUriToTemp(coreBackend, uri)
                    ?: return@withContext """{"error":"Failed to copy SAF file to temp"}"""
                var retainedForFfmpeg = false
                try {
                    reqObj.put("file_path", tempPath)
                    val raw = coreBackend.reEnrichFile(reqObj.toString())
                    val obj = JSONObject(raw)

                    if (obj.has("error")) {
                        return@withContext raw
                    }

                    val method = obj.optString("method", "")
                    if (method == "ffmpeg") {
                        // MP3/Opus: Dart handles FFmpeg on temp file, then writes back
                        obj.put("temp_path", tempPath)
                        obj.put("saf_uri", filePath)
                        retainedForFfmpeg = true
                        return@withContext obj.toString()
                        // Dart cleans up after FFmpeg + writeTempToSaf.
                    }

                    if (!writeUriFromPath(uri, tempPath)) {
                        return@withContext """{"error":"Failed to write enriched metadata back to SAF file"}"""
                    }
                    if (obj.optBoolean("write_external_lrc", false) &&
                        !writeSafSidecarLrc(uri, obj.optString("lyrics", ""))) {
                        return@withContext errorJson(
                            "Metadata was saved, but the LRC lyrics file could not be updated"
                        )
                    }
                    raw
                } finally {
                    if (!retainedForFfmpeg) {
                        try { File(tempPath).delete() } catch (_: Exception) {}
                    }
                }
            } else {
                coreBackend.reEnrichFile(requestJson)
            }
        } catch (e: Exception) {
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleReadAudioMetadata(call: MethodCall, result: MethodChannel.Result) {
    val filePath = call.argument<String>("file_path") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            if (filePath.startsWith("content://")) {
                val uri = Uri.parse(filePath)
                val metadata = readAudioMetadataFromUri(
                    coreBackend,
                    uri,
                    coverCacheKey = buildLibraryCoverCacheKey(filePath, 0),
                )
                    ?: return@withContext """{"error":"Failed to read SAF audio metadata"}"""
                metadata.put("filePath", filePath)
                metadata.toString()
            } else {
                coreBackend.readAudioMetadata(filePath, "", "")
            }
        } catch (e: Exception) {
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}

internal suspend fun MainActivity.handleParseCueSheet(call: MethodCall, result: MethodChannel.Result) {
    val cuePath = call.argument<String>("cue_path") ?: ""
    val audioDir = call.argument<String>("audio_dir") ?: ""
    val response = withContext(Dispatchers.IO) {
        try {
            if (cuePath.startsWith("content://")) {
                val uri = Uri.parse(cuePath)
                val tempCuePath = copyUriToTemp(coreBackend, uri, ".cue")
                    ?: return@withContext """{"error":"Failed to copy CUE file to temp"}"""
                try {
                    val audioFileName = extractCueAudioFileName(tempCuePath)

                    val parentDir = safParentDir(uri)
                    val audioDoc = if (parentDir != null) {
                        val cueName = try {
                            DocumentFile.fromSingleUri(this@handleParseCueSheet, uri)?.name ?: ""
                        } catch (_: Exception) { "" }
                        findSafCueAudioSibling(this@handleParseCueSheet, parentDir, cueName, audioFileName)
                    } else {
                        null
                    }

                    if (audioDoc == null || !audioDoc.isFile) {
                        return@withContext JSONObject()
                            .put("error", "Audio file not found for CUE sheet")
                            .toString()
                    }

                    // Preview parses the CUE text only; the selected audio
                    // stays in SAF instead of copying a whole album to cache.
                    val resultJson = coreBackend.parseCueSheetWithResolvedAudio(
                        tempCuePath,
                        audioDoc.uri.toString(),
                    )
                    JSONObject(resultJson)
                        .put("cue_path", cuePath)
                        .toString()
                } finally {
                    try { File(tempCuePath).delete() } catch (_: Exception) {}
                }
            } else {
                coreBackend.parseCueSheet(cuePath, audioDir)
            }
        } catch (e: Exception) {
            """{"error":${org.json.JSONObject.quote(e.message ?: "unknown")}}"""
        }
    }
    result.success(response)
}
