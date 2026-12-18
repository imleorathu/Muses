package com.musesapp.muses

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.DigestInputStream
import java.security.MessageDigest

/** Match only exact descendants of an Android external-storage tree grant. */
internal fun indexedAudioDocumentId(path: String, treeId: String): String? {
    val primary = "/storage/emulated/0/"
    val device = when {
        path.startsWith(primary) -> "primary"
        path.startsWith("/storage/") -> path.removePrefix("/storage/").substringBefore('/')
        else -> return null
    }
    if (device.isBlank() || device == "emulated" || device == "self") return null
    val prefix = if (path.startsWith(primary)) primary else "/storage/$device/"
    if (!path.startsWith(prefix) || !treeId.startsWith("$device:")) return null
    val relative = path.removePrefix(prefix)
    if (relative.split('/').any { it.isEmpty() || it == "." || it == ".." }) return null
    val folder = treeId.substringAfter(':').trimEnd('/')
    if (folder.isNotEmpty() && !relative.startsWith("$folder/")) return null
    return "$device:$relative"
}

/** Verify the provider committed the edited bytes, even for a same-size edit.
 * Open the input before asking Android to truncate the original document. */
internal fun writeVerifiedAudio(
    staged: File,
    openOutput: () -> OutputStream?,
    reopenDocument: () -> InputStream?,
): Boolean {
    val size = staged.length()
    if (!staged.isFile || size <= 0L) return false
    val digest = MessageDigest.getInstance("SHA-256")
    val buffer = ByteArray(256 * 1024)
    val copied = DigestInputStream(staged.inputStream(), digest).use { input ->
        val stream = openOutput() ?: return false
        stream.use { output ->
            var total = 0L
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                output.write(buffer, 0, count)
                total += count
            }
            total
        }
    }
    if (copied != size) return false
    val expected = digest.digest()
    val stored = reopenDocument() ?: return false
    stored.use {
        while (true) {
            val count = it.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
    }
    return expected.contentEquals(digest.digest())
}

/** SAF has no atomic replace for a stable document URI. Keep a private recovery
 * copy until either the new bytes or a rollback have been read back successfully. */
internal fun replaceIndexedAudio(
    staged: File,
    recoveryDirectory: File,
    openOutput: () -> OutputStream?,
    reopenDocument: () -> InputStream?,
): Boolean {
    if (!staged.isFile || staged.length() == 0L) return false
    val backup = File.createTempFile("audio-recovery-", ".bak", recoveryDirectory)
    var retainBackup = false
    try {
        val bytes = reopenDocument()?.use { input ->
            backup.outputStream().use { output ->
                input.copyTo(output, 256 * 1024).also { output.fd.sync() }
            }
        } ?: return false
        if (bytes == 0L || bytes != backup.length()) return false
        var opened = false
        try {
            if (writeVerifiedAudio(staged, {
                    openOutput()?.also { opened = true }
                }, reopenDocument)
            ) return true
        } catch (failure: Exception) {
            if (!opened) throw failure
        }
        if (opened) {
            retainBackup = true
            if (!writeVerifiedAudio(backup, openOutput, reopenDocument)) {
                throw java.io.IOException("Audio restore failed, retained ${backup.name}")
            }
            retainBackup = false
        }
        return false
    } finally {
        if (!retainBackup) backup.delete()
    }
}
