package com.musesapp.muses

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Registers what playback needs on the shared engine before Dart starts,
 * whichever component creates it. A media browser such as Android Auto
 * starts the engine through AudioService without an Activity, and the app
 * then browses, searches and plays the Library until one attaches.
 */
internal object SharedEngineChannels {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    fun configure(context: Context, engine: FlutterEngine) {
        engine.plugins.add(LocalNetworkPlugin())
        engine.plugins.add(CastOutputPlugin())
        engine.plugins.add(UsbBitPerfectPlugin())
        engine.plugins.add(Media3PlayerPlugin())
        engine.plugins.add(MusicHapticsPlugin())
        engine.plugins.add(LockScreenStatePlugin())
        PlayerWidgetBridge.attach(context, engine)
        registerPlaybackBackend(context, MethodChannel(engine.dartExecutor.binaryMessenger, BACKEND_CHANNEL))
        registerRendererChannel(context, MethodChannel(engine.dartExecutor.binaryMessenger, RENDERER_CHANNEL))
        MethodChannel(engine.dartExecutor.binaryMessenger, COVERS_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "provider") {
                result.success(CoverContentProvider.describe(context))
            } else {
                result.notImplemented()
            }
        }
    }

    /**
     * The Liquid Glass renderer choice. The engine reads it only when it
     * starts, so "restart" relaunches the app in a new process.
     */
    private fun registerRendererChannel(context: Context, channel: MethodChannel) {
        val app = context.applicationContext
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> result.success(rendererState(app))
                "setLiquidGlass" -> result.success(
                    setLiquidGlassOptIn(app, call.arguments as? Boolean ?: false),
                )
                "restart" -> {
                    result.success(true)
                    // Let the reply go out before the process is replaced.
                    Handler(Looper.getMainLooper()).post { RestartActivity.restart(app) }
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The backend methods playback calls. MainActivity replaces this handler
     * with the whole backend channel when it attaches; until then the other
     * methods are not implemented.
     */
    private fun registerPlaybackBackend(context: Context, channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            scope.launch {
                try {
                    when (call.method) {
                        "safExists" -> context.handleSafExists(call, result)
                        "safExistsBatch" -> context.handleSafExistsBatch(call, result)
                        "safOpenPlaybackLease" -> context.handleSafOpenPlaybackLease(call, result)
                        "safClosePlaybackLease" -> handleSafClosePlaybackLease(call, result)
                        "readFileMetadata" -> context.handleReadFileMetadata(call, result, createCoreBackend(context))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error(ForegroundServiceStartPolicy.errorCode(e), e.message, null)
                }
            }
        }
    }

    private const val BACKEND_CHANNEL = "com.musesapp.muses/backend"
    private const val COVERS_CHANNEL = "com.musesapp.muses/covers"
    private const val RENDERER_CHANNEL = "com.musesapp.muses/renderer"
}
