package com.musesapp.muses

import android.content.SharedPreferences
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

class SetupFolderPickerStoreTest {
    private class Disk {
        val values = mutableMapOf<String, Any?>()
        var failNextCommit = false
        val preferences = Proxy.newProxyInstance(
            SharedPreferences::class.java.classLoader,
            arrayOf(SharedPreferences::class.java),
        ) { _, method, args ->
            when (method.name) {
                "getBoolean", "getString" -> values[args!![0]] ?: args[1]
                "edit" -> editor()
                else -> throw AssertionError(method.name)
            }
        } as SharedPreferences

        private fun editor(): SharedPreferences.Editor {
            val changes = mutableMapOf<String, Any?>()
            var clear = false
            return Proxy.newProxyInstance(
                SharedPreferences.Editor::class.java.classLoader,
                arrayOf(SharedPreferences.Editor::class.java),
            ) { proxy, method, args ->
                when (method.name) {
                    "clear" -> { clear = true; proxy }
                    "putString", "putBoolean" -> {
                        changes[args!![0] as String] = args[1]
                        proxy
                    }
                    "remove" -> { changes[args!![0] as String] = null; proxy }
                    "commit" -> {
                        if (failNextCommit) {
                            failNextCommit = false
                            false
                        } else {
                            if (clear) values.clear()
                            changes.forEach { (key, value) ->
                                if (value == null) values.remove(key) else values[key] = value
                            }
                            true
                        }
                    }
                    else -> throw AssertionError(method.name)
                }
            } as SharedPreferences.Editor
        }
    }

    private val payload = """{"tree_uri":"content://media/tree/music","volume_id":"ABCD","is_removable":true}"""

    @Test fun ordinaryPickerDoesNotRetainSetupResult() {
        val disk = Disk()
        val store = SetupFolderPickerStore(disk.preferences)
        store.begin(false)
        assertFalse(store.complete(payload))
        assertNull(store.read())
    }

    @Test fun setupSelectionSurvivesStoreRecreationUntilMatchingAcknowledgement() {
        val disk = Disk()
        SetupFolderPickerStore(disk.preferences).apply {
            begin(true)
            assertTrue(complete(payload))
        }
        val recreated = SetupFolderPickerStore(disk.preferences)
        assertEquals(payload, recreated.read())
        recreated.acknowledge("stale payload")
        assertEquals(payload, recreated.read())
        recreated.acknowledge(payload)
        assertNull(recreated.read())
        assertFalse(recreated.complete(payload))
    }

    @Test fun cancellationIsRetainedAndAcknowledgedWithoutASelection() {
        val store = SetupFolderPickerStore(Disk().preferences)
        store.begin(true)
        assertTrue(store.complete(null))
        assertEquals("{}", store.read())
        store.acknowledge("{}")
        assertNull(store.read())
        store.begin(true)
        assertTrue(store.complete(payload))
    }

    @Test fun staleAcknowledgementCannotRemoveANewerSelection() {
        val store = SetupFolderPickerStore(Disk().preferences)
        store.begin(true)
        store.complete(payload)
        store.begin(true)
        store.complete("new selection")
        store.acknowledge(payload)
        assertEquals("new selection", store.read())
    }

    @Test fun failedBeginPreservesThePreviousResult() {
        val disk = Disk()
        val store = SetupFolderPickerStore(disk.preferences)
        store.begin(true)
        store.complete(payload)
        disk.failNextCommit = true
        assertThrows(IllegalStateException::class.java) { store.begin(true) }
        assertEquals(payload, store.read())
    }

    @Test fun failedCompletionRetainsPendingStateForRetry() {
        val disk = Disk()
        val store = SetupFolderPickerStore(disk.preferences)
        store.begin(true)
        disk.failNextCommit = true
        assertThrows(IllegalStateException::class.java) { store.complete(payload) }
        assertNull(store.read())
        assertTrue(store.complete(payload))
        assertEquals(payload, store.read())
    }

    @Test fun failedAcknowledgementIsReportedAndKeepsTheResultForRetry() {
        val disk = Disk()
        val store = SetupFolderPickerStore(disk.preferences)
        store.begin(true)
        store.complete(payload)
        disk.failNextCommit = true
        assertThrows(IllegalStateException::class.java) { store.acknowledge(payload) }
        assertEquals(payload, store.read())
        store.acknowledge(payload)
        assertNull(store.read())
    }
}
