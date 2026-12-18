package com.musesapp.muses

import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class IndexedAudioStorageTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun grantMustCoverTheExactFileAndVolume() {
        val track = "/storage/emulated/0/Music/Album/Title #2.flac"
        assertEquals("primary:Music/Album/Title #2.flac", indexedAudioDocumentId(track, "primary:Music"))
        assertEquals("ABCD-1234:Music/song.mp3", indexedAudioDocumentId("/storage/ABCD-1234/Music/song.mp3", "ABCD-1234:Music"))
        assertNull(indexedAudioDocumentId(track, "primary:Mus"))
        assertNull(indexedAudioDocumentId(track, "ABCD-1234:Music"))
        assertNull(indexedAudioDocumentId("/storage/emulated/0/Music/../file", "primary:Music"))
        assertNull(indexedAudioDocumentId("/storage/emulated/0/Music", "primary:Music"))
    }

    @Test fun commitRequiresTheEditedBytesInTheOriginalDocument() {
        val original = temp.newFile("original.mp3").apply { writeText("old music tags") }
        val staged = temp.newFile("edited.mp3").apply { writeText("new music tags") }
        assertFalse(writeVerifiedAudio(staged, { ByteArrayOutputStream() }, original::inputStream))
        assertFalse(writeVerifiedAudio(staged, { null }, original::inputStream))
        assertTrue(writeVerifiedAudio(staged, original::outputStream, original::inputStream))
        assertEquals("new music tags", original.readText())
    }

    @Test fun emptyOrMissingStageNeverTruncatesTheOriginal() {
        val empty = temp.newFile()
        for (file in listOf(empty, File(temp.root, "missing"))) {
            assertFalse(writeVerifiedAudio(file, { error("opened original") }, { null }))
        }
    }

    @Test fun partialProviderWriteRestoresOriginalBytes() {
        val original = temp.newFile().apply { writeText("original audio") }
        val staged = temp.newFile().apply { writeText("new audio") }
        var attempts = 0
        val result = replaceIndexedAudio(staged, temp.root, {
            if (++attempts == 1) {
                original.writeText("partial")
                object : java.io.OutputStream() {
                    override fun write(b: Int) = throw java.io.IOException("storage full")
                }
            } else original.outputStream()
        }, original::inputStream)
        assertFalse(result)
        assertEquals("original audio", original.readText())
        assertEquals(2, temp.root.listFiles()!!.size)
    }

    @Test fun failedRestoreKeepsPrivateRecoveryCopy() {
        val original = temp.newFile().apply { writeText("original audio") }
        val staged = temp.newFile().apply { writeText("new audio") }
        val result = runCatching {
            replaceIndexedAudio(staged, temp.root, {
                original.writeText("corrupted")
                ByteArrayOutputStream()
            }, original::inputStream)
        }
        assertTrue(result.exceptionOrNull() is java.io.IOException)
        assertEquals("original audio", temp.root.listFiles()!!.single { it.extension == "bak" }.readText())
    }
}
