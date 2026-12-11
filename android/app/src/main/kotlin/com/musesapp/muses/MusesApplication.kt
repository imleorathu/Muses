package com.musesapp.muses

import android.app.Application
import android.content.ComponentCallbacks2
import android.os.Build
import com.ryanheise.audioservice.AudioServicePlugin

class MusesApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // RestartActivity's short-lived process needs none of the app's setup.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            getProcessName().endsWith(":restart")
        ) {
            return
        }
        AppCrashReporter.initialize(this)
        MainThreadWatchdog.start()
        // audio_service creates the cached engine before a FlutterFragment can
        // supply shell args, including when playback starts without an Activity.
        AudioServicePlugin.setFlutterEngineArguments(flutterRendererShellArgs(this))
        AudioServicePlugin.setFlutterEngineConfigurator(SharedEngineChannels::configure)
        AudioServicePlugin.setQueueArtResolver(CoverContentProvider.queueArtResolver(this))
        AudioServicePlugin.setResourceResolver { resource ->
            when (resource) {
                "mipmap/ic_launcher" -> R.mipmap.ic_launcher
                "drawable/ic_launcher_monochrome" -> R.mipmap.ic_launcher_monochrome
                "drawable/ic_notification_muses" -> R.drawable.ic_notification_muses
                "drawable/ic_notification_airplay" -> R.drawable.ic_notification_airplay
                "drawable/ic_notification_star" -> R.drawable.ic_notification_star
                "drawable/ic_notification_star_filled" -> R.drawable.ic_notification_star_filled
                "drawable/ic_notification_shuffle" -> R.drawable.ic_notification_shuffle
                "drawable/ic_notification_shuffle_on" -> R.drawable.ic_notification_shuffle_on
                "drawable/ic_widget_previous" -> R.drawable.ic_widget_previous
                "drawable/ic_widget_next" -> R.drawable.ic_widget_next
                "drawable/ic_widget_play" -> R.drawable.ic_widget_play
                "drawable/ic_widget_pause" -> R.drawable.ic_widget_pause
                else -> 0
            }
        }
    }

    private val memoryExecutor = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "muses-memory-trim").apply { isDaemon = true }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        // Note: TRIM_MEMORY_UI_HIDDEN (20) > TRIM_MEMORY_RUNNING_LOW (10), so
        // distinguish foreground running-memory trim levels (< UI_HIDDEN) from
        // background/cached trim levels (>= UI_HIDDEN).
        val underPressure = level >= ComponentCallbacks2.TRIM_MEMORY_MODERATE ||
            (level in ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW until ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN)
        if (underPressure) {
            memoryExecutor.execute {
                runCatching { RustCoreBackend.releaseMemoryUnderPressure() }
            }
        } else if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            memoryExecutor.execute {
                runCatching { RustCoreBackend.releaseIdleResources() }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onLowMemory() {
        super.onLowMemory()
        memoryExecutor.execute {
            runCatching { RustCoreBackend.releaseMemoryUnderPressure() }
        }
    }
}
