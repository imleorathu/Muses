package com.musesapp.muses.updates

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.IOException
import java.io.InputStream

class ReleaseTest {
    private val installed = Installed("1.2.0", 4005, byteArrayOf(1))
    private val device = listOf("arm64-v8a", "armeabi-v7a")
    private val bytes = "example".toByteArray()
    private val asset = Asset("https://example.com", bytes.size.toLong(), APK)
    private val target = Candidate("1.3.0", 4006, device.first(), asset, bytes.digest(), 0, false)

    private fun release() = JSONObject().apply {
        put("tag_name", "v1.3.0")
        put("name", "Release")
        put("body", "Notes")
        put("draft", false)
        put("prerelease", false)
        put("html_url", "$PROJECT/tag/v1.3.0")
        put("published_at", "2026-12-22T00:00:00Z")
        put("assets", JSONArray().apply {
            for (abi in device + listOf("universal", "x86_64")) {
                val name = "Muses-v1.3.0-$abi.apk"
                put(JSONObject().put("name", name).put("size", bytes.size)
                    .put("state", "uploaded").put("content_type", APK)
                    .put("browser_download_url", "$PROJECT/download/v1.3.0/$name"))
            }
        })
    }

    private fun manifest() = JSONObject().apply {
        put("version", target.version)
        put("packageName", APP_ID)
        put("minimumSupportedVersionCode", 4006)
        put("assets", JSONArray().apply {
            for (abi in device + "universal" + "x86_64") {
                put(JSONObject().put("abi", abi).put("versionCode", 4006)
                    .put("supportedAbis", JSONArray(if (abi == "universal") device else listOf(abi)))
                    .put("fileName", "Muses-v1.3.0-$abi.apk")
                    .put("sha256", target.sha).put("size", bytes.size))
            }
        })
    }

    @Test fun stableVersionsAndInvalidTags() {
        assertTrue(compareVersions("1.10.0", "1.9.0") > 0)
        assertTrue(compareVersions("1.0.0", "1.0.1") < 0)
        assertEquals(0, compareVersions("1.0.0", "1.0.0"))
        for (tag in listOf("1.2", "1.2.0-beta", "1.2.0-rc1", "1.2.0-alpha", "01.0.0")) {
            assertThrows(UpdateError::class.java) { compareVersions(tag, "1.0.0") }
        }
        for (key in listOf("draft", "prerelease")) {
            assertThrows(UpdateError::class.java) { Release(release().put(key, true)) }
        }
        assertThrows(UpdateError::class.java) { Release(release().put("name", "Release Candidate")) }
        assertThrows(Exception::class.java) { Release(JSONObject()) }
    }

    @Test fun compatibleVariantsAndMinimum() {
        val r = Release(release())
        val m = manifest()
        assertEquals(4006L, r.select(m, installed, device).minimum)
        for (abi in device + "x86_64") {
            assertEquals(abi, r.select(m, installed, listOf(abi)).abi)
        }
        m.getJSONArray("assets").remove(0)
        assertEquals("universal", r.select(m, installed, listOf(device.first())).abi)
        assertThrows(UpdateError::class.java) { r.select(m, installed, listOf("x86")) }
        for (code in listOf(4006L, 4007L)) {
            assertThrows(UpdateError::class.java) { r.select(m, installed.copy(code = code), device) }
        }
        assertThrows(UpdateError::class.java) { r.select(m.put("packageName","other"), installed, device) }
    }

    @Test fun invalidAssetNamesAndSizes() {
        for (name in listOf("debug.apk", "unsigned.apk", "test.apk", "development.apk")) {
            val m = manifest()
            m.getJSONArray("assets").getJSONObject(0).put("fileName", name)
            assertThrows(UpdateError::class.java) { Release(release()).select(m, installed, device) }
        }
        val info = release()
        info.getJSONArray("assets").getJSONObject(0).put("size", 1)
        assertThrows(UpdateError::class.java) { Release(info).select(manifest(), installed, device) }
        assertThrows(UpdateError::class.java) { Release(release().put("assets",JSONArray())).select(manifest(), installed, device) }
    }

    @Test fun verifyDownloadCleanupAndRetry() {
        val tmp = File.createTempFile("test-apk", ".part")
        fun copy(stream: InputStream, free: Long = Long.MAX_VALUE, cancel: Boolean = false) =
            copyVerified(stream, tmp, target, free, { cancel }, {})
        try {
            assertThrows(IOException::class.java) { copy(object : InputStream() {
                override fun read(): Int = throw IOException("interrupted")
            }) }
            assertFalse(tmp.exists())
            assertThrows(UpdateError::class.java) { copy(bytes.inputStream(), 1) }
            assertThrows(UpdateError::class.java) { copy(bytes.inputStream(), cancel = true) }
            assertThrows(UpdateError::class.java) { copy(bytes.reversedArray().inputStream()) }
            assertThrows(UpdateError::class.java) { copy(byteArrayOf(0).inputStream()) }
            assertFalse(tmp.exists())
            copy(bytes.inputStream())
            assertArrayEquals(bytes, tmp.readBytes())
            assertThrows(IOException::class.java) { archiveAbis(tmp) }
        } finally {
            tmp.delete()
        }
    }

    @Test fun rejectWrongSignerAndPackage() {
        for (id in listOf(APP_ID, "other")) {
            assertThrows(UpdateError::class.java) {
                validateArchive(target, installed, id, target.version, target.code, "invalid",
                    false, device.toSet(), device)
            }
        }
        assertThrows(UpdateError::class.java) { verifyManifest(bytes, bytes, bytes) }
    }

    @Test fun intervalRateLimitsAndNotificationDeduplication() {
        assertFalse(due(INTERVAL, 1, true, false))
        assertTrue(due(INTERVAL + 1, 1, true, false))
        assertTrue(due(10, 1, false, true))
        assertFalse(due(INTERVAL + 1, 1, false, false))
        assertEquals("rate", httpError(403))
        assertEquals("rate", httpError(429))
        assertEquals("network", httpError(503))
        assertFalse(UpdateNotice.shouldPost("1.1.0", null, false))
        assertFalse(UpdateNotice.shouldPost("1.1.0", "1.1.0", true))
        assertTrue(UpdateNotice.shouldPost("1.2.0", "1.1.0", true))
    }
}
