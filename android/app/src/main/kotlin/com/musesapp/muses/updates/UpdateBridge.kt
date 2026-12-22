package com.musesapp.muses.updates

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import com.musesapp.muses.MainActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class UpdateBridge(private val activity: MainActivity) {
    private val manager by lazy { UpdateManager.get(activity) }
    private var channel: MethodChannel? = null
    private var pendingTap = false
    private var attached = false
    private val installer = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        // A successful replacement kills this process. Only PackageManager on
        // the next launch can confirm the actual installed version.
        if (it.resultCode != Activity.RESULT_OK) {
            manager.run(if (it.resultCode == Activity.RESULT_CANCELED) "installCancelled" else "installFailed")
        } else manager.run("refresh")
    }

    private fun permitted() = Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls()
    private val permission = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        manager.run(if (permitted()) "permissionGranted" else "denied")
    }

    fun consume(intent: Intent?) {
        if (intent?.action != UpdateNotice.ACTION) return
        intent.action = Intent.ACTION_MAIN
        if (attached) channel?.invokeMethod("open", null) else pendingTap = true
    }

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "$APP_ID/updates").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "refresh" -> {
                            attached = true
                            manager.run("refresh")
                            if (pendingTap) {
                                pendingTap = false
                                invokeMethod("open", null)
                            }
                        }
                        "check", "download", "cancel", "dismiss", "notifications", "automatic" ->
                            manager.run(call.method, call.arguments == true)
                        "settings" -> if (Build.VERSION.SDK_INT >= 26) {
                            permission.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$APP_ID")))
                        }
                        "install" -> if (!permitted()) manager.run("permission") else {
                            manager.run("install") { file ->
                                activity.runOnUiThread {
                                    try {
                                        val uri = FileProvider.getUriForFile(activity, "$APP_ID.fileProvider", file)
                                        installer.launch(Intent(Intent.ACTION_VIEW)
                                            .setDataAndType(uri, APK)
                                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            .putExtra(Intent.EXTRA_RETURN_RESULT, true))
                                    } catch (_: Exception) {
                                        manager.run("installFailed")
                                    }
                                }
                            }
                        }
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (_: Exception) {
                    result.error("installFailed", null, null)
                }
            }
        }
        manager.listener = { state ->
            activity.runOnUiThread { channel?.invokeMethod("state", state) }
        }
    }

    fun disconnect() {
        manager.listener = null
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
