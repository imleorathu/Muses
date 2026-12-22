package com.musesapp.muses.updates

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.util.Base64
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal const val INTERVAL = 6 * 60 * 60 * 1000L
internal fun due(now: Long, last: Long, enabled: Boolean, manual: Boolean) =
    manual || (enabled && (last <= 0 || now < last || now - last >= INTERVAL))

internal fun httpError(code: Int) = when (code) {
    403, 429 -> "rate"
    404 -> "incompatible"
    else -> "network"
}

@Suppress("DEPRECATION")
private fun PackageInfo.identity(): Installed {
    val signers = if (Build.VERSION.SDK_INT >= 28) signingInfo?.apkContentsSigners else signatures
    val signer = signers?.singleOrNull() ?: throw UpdateError("signature")
    val code = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()
    return Installed(versionName.orEmpty(), code, signer.toByteArray())
}

internal class UpdateManager private constructor(private val context: Context) {
    companion object {
        @Volatile private var instance: UpdateManager? = null
        fun get(context: Context): UpdateManager = instance ?: synchronized(this) {
            instance ?: UpdateManager(context.applicationContext).also { instance = it }
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val checking = AtomicBoolean()
    private val transferring = AtomicBoolean()
    private val cancelled = AtomicBoolean()
    @Volatile private var download: Call? = null
    @Volatile var listener: ((Map<String, Any>) -> Unit)? = null
    private val prefs by lazy { context.getSharedPreferences("muses_apk_updates", Context.MODE_PRIVATE) }
    private val folder by lazy { File(context.cacheDir, "app-updates").apply { mkdirs() } }
    private val apk by lazy { File(folder, "verified.apk") }
    private val part by lazy { File(folder, "partial.apk") }
    private val client by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .connectTimeout(12, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build()
    }
    @Suppress("DEPRECATION")
    private val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    private val installed by lazy { context.packageManager.getPackageInfo(APP_ID, flags).identity() }
    private val supported = Build.SUPPORTED_ABIS.toList()
    private var release: Release? = null
    private var candidate: Candidate? = null
    private var phase = "idle"
    private var error = ""
    private var received = 0L
    private var speed = 0L
    private var initialized = false
    private var ready = false
    private var installedNow = false
    private val automatic get() = prefs.getBoolean("automatic", true)
    private val notifications get() = prefs.getBoolean("notifications", true)
    private val last get() = prefs.getLong("last", 0)
    private val dismissed get() = prefs.getString("dismissed", "") == candidate?.version

    private fun emit() {
        val c = candidate
        listener?.invoke(mapOf(
            "current" to installed.version, "code" to installed.code,
            "version" to release?.version.orEmpty(), "title" to release?.title.orEmpty(),
            "notes" to release?.notes.orEmpty(), "date" to release?.date.orEmpty(),
            "url" to (release?.page ?: PROJECT), "last" to last,
            "available" to (c != null), "size" to (c?.asset?.size ?: 0L),
            "targetCode" to (c?.code ?: 0L), "critical" to (c?.critical == true),
            "unsupported" to ((c?.minimum ?: 0) > installed.code),
            "automatic" to automatic, "notifications" to notifications,
            "granted" to UpdateNotice.allowed(context), "dismissed" to dismissed,
            "phase" to phase, "error" to error, "ready" to ready,
            "received" to received, "speed" to speed, "success" to installedNow,
        ))
    }

    private fun restore() {
        if (initialized) return
        part.delete()
        val previous = prefs.getLong("installed", -1)
        val changed = previous != installed.code || prefs.getString("repo", "") != REPO
        if (changed) {
            installedNow = previous > 0 && installed.code > previous &&
                installed.code == prefs.getLong("pending", -1) &&
                installed.version == prefs.getString("pendingVersion", "")
            prefs.edit().putLong("installed", installed.code).putString("installedName", installed.version)
                .putString("repo", REPO).remove("pending").remove("pendingVersion")
                .remove("cached").remove("last").remove("attempt").remove("notified")
                .remove("dismissed").apply()
            apk.delete()
            UpdateNotice.clear(context)
        } else {
            val cached = prefs.getString("cached", null)
            if (cached != null) runCatching {
                val data = JSONObject(cached)
                val info = Release(data.getJSONObject("release"))
                val c = if (data.has("manifest")) parse(info,
                    Base64.decode(data.getString("manifest"), Base64.DEFAULT),
                    Base64.decode(data.getString("signature"), Base64.DEFAULT)) else null
                release = info
                candidate = c
                if (c != null && apk.exists()) {
                    verify(apk, c)
                    ready = true
                    received = apk.length()
                }
                if (c == null && compareVersions(info.version, installed.version) > 0) error = "incompatible"
            }.onFailure {
                apk.delete()
                prefs.edit().remove("last").apply()
            }
            if (prefs.contains("pending")) {
                error = "installFailed"
                prefs.edit().remove("pending").remove("pendingVersion").apply()
            }
        }
        initialized = true
    }

    fun run(action: String, value: Boolean = false, launch: ((File) -> Unit)? = null): java.util.concurrent.Future<*> {
        if (action == "download") {
            if (!transferring.compareAndSet(false, true)) return executor.submit { emit() }
            cancelled.set(false)
        }
        if (action == "cancel") {
            cancelled.set(true)
            download?.cancel()
        }
        val check = action in listOf("refresh", "check", "worker")
        if (check && !checking.compareAndSet(false, true)) return executor.submit { emit() }
        return executor.submit {
            try {
                restore()
                if (ready && !apk.exists()) ready = false
                when (action) {
                    "refresh", "check", "worker" -> {
                        if (action == "refresh") runCatching { UpdateNotice.schedule(context, automatic) }
                        val now = System.currentTimeMillis()
                        val manual = action == "check"
                        emit()
                        val since = now - prefs.getLong("attempt", 0)
                        if (due(now, last, automatic, manual) && (manual || since !in 0..299999L)) {
                            prefs.edit().putLong("attempt", now).apply()
                            phase = "checking"
                            error = ""
                            emit()
                            discover()
                        }
                    }
                    "dismiss" -> {
                        prefs.edit().putString("dismissed", candidate?.version).apply()
                        UpdateNotice.clear(context)
                    }
                    "automatic", "notifications" -> {
                        prefs.edit().putBoolean(action, value).apply()
                        if (action == "automatic") runCatching { UpdateNotice.schedule(context, value) }
                        if (action == "notifications" && !value) UpdateNotice.clear(context)
                    }
                    "download" -> if (!ready) transfer(candidate ?: throw UpdateError("incompatible"))
                    "install" -> {
                        val c = candidate ?: throw UpdateError("invalid")
                        ensure(ready)
                        phase = "verifying"
                        error = ""
                        emit()
                        ready = false
                        verify(apk, c)
                        ready = true
                        prefs.edit().putLong("pending", c.code).putString("pendingVersion", c.version).commit()
                        launch?.invoke(apk)
                    }
                    "denied", "installFailed", "installCancelled", "permission" -> {
                        prefs.edit().remove("pending").remove("pendingVersion").apply()
                        error = action
                    }
                    "permissionGranted" -> error = ""
                }
                candidate?.let { if (!dismissed && notifications) UpdateNotice.post(context, prefs, it.version) }
            } catch (e: Exception) {
                error = when {
                    e is UpdateError -> e.reason
                    e.message?.contains("ENOSPC") == true -> "storage"
                    e is IOException -> "network"
                    else -> "invalid"
                }
                if (action == "download" && cancelled.get()) error = "cancelled"
            } finally {
                phase = "idle"
                if (check) checking.set(false)
                if (action == "download") transferring.set(false)
                runCatching { emit() }
            }
        }
    }

    private fun parse(info: Release, bytes: ByteArray, signature: ByteArray): Candidate {
        verifyManifest(installed.certificate, bytes, signature)
        return info.select(JSONObject(String(bytes, Charsets.UTF_8)), installed, supported)
    }

    private fun discover() {
        val json = JSONObject(String(read(API, 524288), Charsets.UTF_8))
        val info = Release(json)
        val cache = JSONObject().put("release", json)
        var next: Candidate? = null
        if (compareVersions(info.version, installed.version.removeSuffix("-debug")) > 0) {
            try {
                fun metadata(name: String, max: Int): ByteArray {
                    val asset = info.metadata(name)
                    ensure(asset.size in 1..max.toLong())
                    return read(asset.url, max).also { ensure(it.size.toLong() == asset.size) }
                }
                val bytes = metadata(MANIFEST, 65536)
                val signature = metadata("$MANIFEST.sig", 2048)
                next = parse(info, bytes, signature)
                cache.put("manifest", Base64.encodeToString(bytes, Base64.NO_WRAP))
                cache.put("signature", Base64.encodeToString(signature, Base64.NO_WRAP))
            } catch (e: UpdateError) {
                if (e.reason != "incompatible") throw e
                error = e.reason
            }
        }
        if (next != candidate) {
            ready = false
            received = 0
            apk.delete()
            UpdateNotice.clear(context)
        }
        release = info
        candidate = next
        prefs.edit().putString("cached", cache.toString()).putLong("last", System.currentTimeMillis()).apply()
    }

    private fun open(url: String, isDownload: Boolean): Response {
        var request = Request.Builder().url(url).header("Accept-Encoding", "identity")
            .header("User-Agent", "Muses-Android").build()
        repeat(5) {
            val call = client.newCall(request)
            if (isDownload) {
                download = call
                ensure(!cancelled.get(), "cancelled")
            } else call.timeout().timeout(35, TimeUnit.SECONDS)
            val response = call.execute()
            if (response.code == 200) return response
            response.use {
                if (!it.isRedirect) throw UpdateError(httpError(it.code))
                val location = it.header("Location") ?: throw UpdateError("invalid")
                val next = request.url.resolve(location) ?: throw UpdateError("invalid")
                ensure(next.isHttps && next.port == 443 && next.username.isEmpty() && next.password.isEmpty() &&
                    next.host in setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com"))
                request = request.newBuilder().url(next).build()
            }
        }
        throw UpdateError("network")
    }

    private fun read(url: String, max: Int) = open(url, false).use {
        val source = it.body?.source() ?: throw UpdateError("network")
        ensure(!source.request(max + 1L))
        source.readByteArray()
    }

    private fun transfer(c: Candidate) {
        phase = "downloading"
        error = ""
        received = 0
        speed = 0
        emit()
        var tick = SystemClock.elapsedRealtime()
        var prior = 0L
        try {
            open(c.asset.url, true).use {
                val body = it.body ?: throw UpdateError("network")
                ensure(body.contentLength() == -1L || body.contentLength() == c.asset.size)
                ensure(it.header("Content-Type")?.substringBefore(';') in listOf(APK, "application/octet-stream"))
                copyVerified(body.byteStream(), part, c, folder.usableSpace, cancelled::get) { bytes ->
                    received = bytes
                    val now = SystemClock.elapsedRealtime()
                    if (now - tick >= 250) {
                        speed = (bytes - prior) * 1000 / (now - tick)
                        prior = bytes
                        tick = now
                        emit()
                    }
                }
            }
            phase = "verifying"
            emit()
            verify(part, c)
            ensure(!cancelled.get(), "cancelled")
            ensure(part.renameTo(apk), "storage")
            ready = true
        } finally {
            download = null
            part.delete()
        }
    }

    private fun verify(file: File, c: Candidate) {
        ensure(file.length() == c.asset.size)
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use {
            val buffer = ByteArray(65536)
            while (true) {
                val n = it.read(buffer)
                if (n < 0) break
                hash.update(buffer, 0, n)
            }
        }
        ensure(hash.digest().hex() == c.sha)
        val info = context.packageManager.getPackageArchiveInfo(file.path, flags) ?: throw UpdateError("invalid")
        val identity = info.identity()
        val unsafe = ApplicationInfo.FLAG_DEBUGGABLE or ApplicationInfo.FLAG_TEST_ONLY
        validateArchive(c, installed, info.packageName, identity.version, identity.code,
            identity.certificate.digest(), ((info.applicationInfo?.flags ?: unsafe) and unsafe) != 0,
            archiveAbis(file), supported)
    }
}
