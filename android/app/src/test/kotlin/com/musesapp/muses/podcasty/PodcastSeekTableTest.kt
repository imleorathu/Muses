package com.musesapp.muses.podcasty

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class PodcastSeekTableTest {
    @get:Rule val folder = TemporaryFolder()

    private fun mp3(marker: String, mono: Boolean = false, tagSize: Int = 200): File {
        val tag = ByteArray(10 + tagSize)
        "ID3".toByteArray().copyInto(tag)
        tag[8] = (tagSize shr 7).toByte()
        tag[9] = (tagSize and 0x7F).toByte()
        val frame = ByteArray(1044)
        byteArrayOf(-1, -5, 0xE0.toByte(), if (mono) 0xC0.toByte() else 0).copyInto(frame)
        marker.toByteArray().copyInto(frame, 4 + if (mono) 17 else 32)
        return folder.newFile().apply { writeBytes(tag + frame + frame) }
    }

    @Test fun onlyTheConstantBitrateMarkerIsCleared() {
        for (mono in listOf(false, true)) {
            val file = mp3("Info", mono)
            val before = file.readBytes()
            assertTrue(disableCbrSeekTable(file))
            val after = file.readBytes()
            val at = 210 + 4 + if (mono) 17 else 32
            assertEquals(before.size, after.size)
            assertEquals((at until at + 4).toList(), before.indices.filter { before[it] != after[it] })
            assertFalse("already exact", disableCbrSeekTable(file))
        }
    }

    @Test fun variableBitrateAndOtherFilesStayUntouched() {
        val files = listOf(mp3("Xing"), mp3("none"), folder.newFile(), folder.newFile().apply { writeBytes(ByteArray(500)) })
        for (file in files) {
            val before = file.readBytes()
            assertFalse(disableCbrSeekTable(file))
            assertArrayEquals(before, file.readBytes())
        }
    }

    @Test fun importsEncodeWithoutASeekTable() {
        val arguments = mp3EncodeArguments("in", File("out.mp3"), "t", "a").toList()
        assertEquals("0", arguments[arguments.indexOf("-write_xing") + 1])
    }
}
