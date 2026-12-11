package com.musesapp.muses

import android.content.Context
import android.os.Build
import java.util.Locale

// Device detection that decides whether Flutter starts with Impeller disabled.
// MainActivity.ImpellerAwareFlutterFragment stays nested in MainActivity
// because proguard-rules.pro keeps it by that name.

private const val SAFE_API_FOR_IMPELLER = 29

private val PROBLEMATIC_GPU_PATTERNS = listOf(
    "adreno (tm) 3",
    "adreno (tm) 4",
    "mali-4",
    "mali-t6",
    "mali-t7",
    "powervr sgx",
    "powervr ge8320",
    "vivante",
    "gc1000",
    "gc2000",
    "gc4000",
    "gc5000",
    "gc7000",
    "gc8000",
    "gc820",
    "gc880",
)

private val PROBLEMATIC_CHIPSETS = listOf(
    "mt6762",
    "mt6765",
    "mt8768",
    "mp0873",
    "msm8974",
    "msm8226",
    "msm8926",
    "apq8084",
)

// Sony Walkman / audio players report MANUFACTURER "SonyAudio" (distinct
// from Xperia phones, which use "Sony"). They ship legacy Vivante GPUs
// whose drivers crash in glLinkProgram with Impeller shaders, and the GL
// renderer string is unavailable when shell args are built, so match on
// the manufacturer instead.
private val PROBLEMATIC_MANUFACTURERS = listOf(
    "sonyaudio",
)

private val PROBLEMATIC_MODELS = listOf(
    "sm-t220",
    "sm-t225",
    "hammerhead",
)

internal fun hasKnownImpellerRasterCrash(sdk: Int, manufacturer: String, model: String): Boolean =
    (sdk == 35 && manufacturer.equals("xiaomi", ignoreCase = true) &&
        (model.equals("25053PC47I", ignoreCase = true) ||
            model.equals("23129RA5FL", ignoreCase = true))) ||
        (sdk == 36 && manufacturer.equals("xiaomi", ignoreCase = true) &&
            model.equals("23090RA98G", ignoreCase = true)) ||
        (sdk == 36 && manufacturer.equals("samsung", ignoreCase = true) &&
            model.equals("SM-S711B", ignoreCase = true)) ||
        (sdk == 33 && manufacturer.equals("sony", ignoreCase = true) &&
            model.equals("SOG04", ignoreCase = true))

// The user's choice to draw Liquid Glass with Impeller on a device that the
// list above sends to Skia. Read before the engine starts, so it is kept in
// plain SharedPreferences rather than Flutter's.
private const val RENDERER_PREFS = "muses_renderer"
private const val LIQUID_GLASS_OPT_IN = "liquid_glass_impeller"

internal fun liquidGlassOptIn(context: Context): Boolean =
    context.getSharedPreferences(RENDERER_PREFS, Context.MODE_PRIVATE)
        .getBoolean(LIQUID_GLASS_OPT_IN, false)

internal fun setLiquidGlassOptIn(context: Context, enabled: Boolean): Boolean =
    context.getSharedPreferences(RENDERER_PREFS, Context.MODE_PRIVATE)
        .edit()
        .putBoolean(LIQUID_GLASS_OPT_IN, enabled)
        .commit()

/** Whether only the known-device list, which the user may override, picks Skia. */
internal fun deviceListForcesSkia(): Boolean =
    hasKnownImpellerRasterCrash(
        Build.VERSION.SDK_INT,
        Build.MANUFACTURER.lowercase(Locale.ROOT),
        Build.MODEL.lowercase(Locale.ROOT),
    ) && !shouldDisableImpeller(ignoreDeviceList = true)

/** What Settings shows about the renderer, and what the next start will use. */
internal fun rendererState(context: Context): Map<String, Any> = mapOf(
    "overridable" to deviceListForcesSkia(),
    "liquidGlassOptIn" to liquidGlassOptIn(context),
)

internal fun flutterRendererShellArgs(context: Context): Array<String> {
    val ignoreDeviceList = liquidGlassOptIn(context)
    if (ignoreDeviceList && deviceListForcesSkia()) {
        android.util.Log.i("Muses", "Using Impeller: Liquid Glass chosen in Settings on ${Build.MODEL}")
    }
    return if (shouldDisableImpeller(ignoreDeviceList)) {
        arrayOf("--enable-impeller=false")
    } else {
        emptyArray()
    }
}

internal fun shouldDisableImpeller(ignoreDeviceList: Boolean = false): Boolean {
    val hardware = Build.HARDWARE.lowercase(Locale.ROOT)
    val board = Build.BOARD.lowercase(Locale.ROOT)
    val model = Build.MODEL.lowercase(Locale.ROOT)
    val device = Build.DEVICE.lowercase(Locale.ROOT)
    val manufacturer = Build.MANUFACTURER.lowercase(Locale.ROOT)

    // Reported Impeller crashes in SaveLayer, Vulkan submission and GLES snapshots.
    // Keep these workarounds scoped to the reported device and Android version.
    if (!ignoreDeviceList && hasKnownImpellerRasterCrash(Build.VERSION.SDK_INT, manufacturer, model)) {
        android.util.Log.i("Muses", "Using Skia for a known Impeller raster crash on $model")
        return true
    }

    for (problematicManufacturer in PROBLEMATIC_MANUFACTURERS) {
        if (manufacturer.contains(problematicManufacturer)) {
            android.util.Log.i("Muses", "Matched problematic manufacturer: $problematicManufacturer")
            return true
        }
    }

    for (problematicModel in PROBLEMATIC_MODELS) {
        if (model.contains(problematicModel) || device.contains(problematicModel)) {
            android.util.Log.i("Muses", "Matched problematic model: $problematicModel")
            return true
        }
    }

    for (chipset in PROBLEMATIC_CHIPSETS) {
        if (hardware.contains(chipset) || board.contains(chipset)) {
            android.util.Log.i("Muses", "Matched problematic chipset: $chipset")
            return true
        }
    }

    if (Build.VERSION.SDK_INT < SAFE_API_FOR_IMPELLER) {
        val gpuRenderer = getGpuRenderer().lowercase(Locale.ROOT)

        for (pattern in PROBLEMATIC_GPU_PATTERNS) {
            if (gpuRenderer.contains(pattern)) {
                android.util.Log.i("Muses", "Matched problematic GPU on old Android: $pattern")
                return true
            }
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            android.util.Log.i("Muses", "Android < 8.0, using Skia for safety")
            return true
        }
    }

    val gpuRenderer = getGpuRenderer().lowercase(Locale.ROOT)
    for (pattern in PROBLEMATIC_GPU_PATTERNS) {
        if (gpuRenderer.contains(pattern)) {
            android.util.Log.i("Muses", "Matched problematic GPU: $pattern")
            return true
        }
    }

    return false
}

/**
 * Note: This may return empty on some devices before OpenGL context is created.
 */
private fun getGpuRenderer(): String {
    return try {
        val currentContext = android.opengl.EGL14.eglGetCurrentContext()
        if (currentContext == null || currentContext == android.opengl.EGL14.EGL_NO_CONTEXT) {
            return ""
        }
        android.opengl.GLES20.glGetString(android.opengl.GLES20.GL_RENDERER) ?: ""
    } catch (e: Exception) {
        ""
    }
}
