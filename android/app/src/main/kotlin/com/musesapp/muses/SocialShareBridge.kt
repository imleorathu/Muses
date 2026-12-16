package com.musesapp.muses

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Handles Android-native social media app detection, Instagram Story sharing,
 * and direct image sharing to WhatsApp, Facebook, and Telegram using secure
 * FileProvider content URIs. Always falls back cleanly (returning false) when
 * a destination is unavailable so Flutter can open the standard share sheet.
 */
object SocialShareBridge {
    private const val CHANNEL = "com.musesapp.muses/social_share"
    private const val INSTAGRAM_PACKAGE = "com.instagram.android"
    private const val INSTAGRAM_STORY_ACTION = "com.instagram.share.ADD_TO_STORY"

    private val WHATSAPP_PACKAGES = listOf("com.whatsapp", "com.whatsapp.w4b")
    private val FACEBOOK_PACKAGES = listOf("com.facebook.katana", "com.facebook.lite")
    private val TELEGRAM_PACKAGES = listOf(
        "org.telegram.messenger",
        "org.telegram.messenger.web",
    )

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isInstagramInstalled" -> {
                    result.success(isPackageInstalled(activity, INSTAGRAM_PACKAGE))
                }
                "getAvailableApps" -> {
                    result.success(
                        mapOf(
                            "instagram" to isPackageInstalled(activity, INSTAGRAM_PACKAGE),
                            "whatsapp" to (firstInstalledPackage(activity, WHATSAPP_PACKAGES) != null),
                            "facebook" to (firstInstalledPackage(activity, FACEBOOK_PACKAGES) != null),
                            "telegram" to (firstInstalledPackage(activity, TELEGRAM_PACKAGES) != null),
                        ),
                    )
                }
                "shareToInstagramStory" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val topColor = call.argument<String>("topBackgroundColor")
                    val bottomColor = call.argument<String>("bottomBackgroundColor")
                    result.success(
                        launchInstagramStory(
                            activity = activity,
                            filePath = filePath,
                            topBackgroundColor = topColor,
                            bottomBackgroundColor = bottomColor,
                        ),
                    )
                }
                "shareToApp" -> {
                    val destination = call.argument<String>("destination")
                    val filePath = call.argument<String>("filePath")
                    val caption = call.argument<String>("caption")
                    if (destination.isNullOrBlank() || filePath.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val targetPackage = when (destination) {
                        "whatsapp" -> firstInstalledPackage(activity, WHATSAPP_PACKAGES)
                        "facebook" -> firstInstalledPackage(activity, FACEBOOK_PACKAGES)
                        "telegram" -> firstInstalledPackage(activity, TELEGRAM_PACKAGES)
                        else -> null
                    }
                    if (targetPackage == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(
                        launchDirectImageShare(
                            activity = activity,
                            packageName = targetPackage,
                            filePath = filePath,
                            caption = caption,
                        ),
                    )
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun firstInstalledPackage(
        activity: Activity,
        candidates: List<String>,
    ): String? = candidates.firstOrNull { isPackageInstalled(activity, it) }

    private fun isPackageInstalled(activity: Activity, packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                activity.packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun launchInstagramStory(
        activity: Activity,
        filePath: String,
        topBackgroundColor: String?,
        bottomBackgroundColor: String?,
    ): Boolean {
        if (!isPackageInstalled(activity, INSTAGRAM_PACKAGE)) return false
        val imageFile = File(filePath)
        if (!imageFile.isFile || !imageFile.canRead()) return false

        return try {
            val contentUri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileProvider",
                imageFile,
            )
            val intent = Intent(INSTAGRAM_STORY_ACTION).apply {
                setPackage(INSTAGRAM_PACKAGE)
                setDataAndType(contentUri, "image/png")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if (!topBackgroundColor.isNullOrBlank()) {
                    putExtra("top_background_color", topBackgroundColor)
                }
                if (!bottomBackgroundColor.isNullOrBlank()) {
                    putExtra("bottom_background_color", bottomBackgroundColor)
                }
            }
            activity.grantUriPermission(
                INSTAGRAM_PACKAGE,
                contentUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
            if (intent.resolveActivity(activity.packageManager) == null) {
                return false
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchDirectImageShare(
        activity: Activity,
        packageName: String,
        filePath: String,
        caption: String?,
    ): Boolean {
        val imageFile = File(filePath)
        if (!imageFile.isFile || !imageFile.canRead()) return false

        return try {
            val contentUri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileProvider",
                imageFile,
            )
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                setPackage(packageName)
                putExtra(Intent.EXTRA_STREAM, contentUri)
                if (!caption.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_TEXT, caption)
                }
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.grantUriPermission(
                packageName,
                contentUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
            if (intent.resolveActivity(activity.packageManager) == null) {
                return false
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
