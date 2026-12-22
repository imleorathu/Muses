package com.musesapp.muses.updates

import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.IOException
import java.security.MessageDigest
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.time.Instant
import java.util.zip.ZipFile

internal const val APP_ID = "com.musesapp.muses"
internal val REPO = if (com.musesapp.muses.BuildConfig.UPDATE_STAGING) "imleorathu/Muses-update-staging" else "imleorathu/Muses"
internal val PROJECT = "https://github.com/$REPO/releases"
internal val API = "https://api.github.com/repos/$REPO/releases/latest"
internal const val CERT = "ddebe531c293fb4a84a0fa1423cb7d660d14c01ff444920990dcec255e689748"
internal const val MANIFEST = "update-manifest.json"
internal const val APK = "application/vnd.android.package-archive"

internal class UpdateError(val reason: String) : IOException(reason)
internal fun ensure(ok: Boolean, reason: String = "invalid") {
    if (!ok) throw UpdateError(reason)
}

internal fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
internal fun ByteArray.digest() = MessageDigest.getInstance("SHA-256").digest(this).hex()

// The installed production certificate supplies the public key. Pin it before
// using it, including on builds signed with a developer certificate.
internal fun verifyManifest(cert: ByteArray, bytes: ByteArray, signature: ByteArray) {
    ensure(cert.digest() == CERT, "signature")
    val key = (CertificateFactory.getInstance("X.509")
        .generateCertificate(cert.inputStream()) as X509Certificate).publicKey
    val verifier = Signature.getInstance(if (key.algorithm == "EC") "SHA256withECDSA" else "SHA256withRSA")
    verifier.initVerify(key)
    verifier.update(bytes)
    ensure(verifier.verify(signature), "signature")
}

internal fun compareVersions(left: String, right: String): Int {
    fun parts(value: String): List<Int> {
        ensure(Regex("""(0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){2}""").matches(value))
        return value.split('.').map(String::toInt)
    }
    val a = parts(left)
    val b = parts(right)
    for (i in 0..2) if (a[i] != b[i]) return a[i].compareTo(b[i])
    return 0
}

private fun JSONObject.number(key: String): Long {
    val value = get(key)
    ensure(value is Int || value is Long)
    return getLong(key)
}

internal data class Installed(val version: String, val code: Long, val certificate: ByteArray)
internal data class Asset(val url: String, val size: Long, val type: String)
internal data class Candidate(
    val version: String, val code: Long, val abi: String, val asset: Asset,
    val sha: String, val minimum: Long, val critical: Boolean,
)

internal class Release(private val json: JSONObject) {
    private val tag = json.getString("tag_name")
    val version = tag.removePrefix("v")
    val title = json.optString("name", "").ifBlank { tag }
    val notes = if (json.isNull("body")) "" else json.getString("body").take(32000)
    val date = json.getString("published_at")
    val page = json.getString("html_url")
    private val assets = mutableMapOf<String, Asset>()

    init {
        ensure(json.get("draft") == false && json.get("prerelease") == false)
        compareVersions(version, version)
        ensure(!Regex("""(?i)\b(alpha|beta|rc|preview|dev|release candidate)\d*\b""").containsMatchIn(title))
        ensure(page == "$PROJECT/tag/$tag" && Instant.parse(date).toEpochMilli() > 0)
        val list = json.getJSONArray("assets")
        for (i in 0 until list.length()) {
            val item = list.getJSONObject(i)
            val name = item.getString("name")
            if (item.optString("state") != "uploaded") continue
            val url = item.getString("browser_download_url")
            if (url != "$PROJECT/download/$tag/$name") continue
            ensure(!assets.containsKey(name))
            assets[name] = Asset(url, item.number("size"), item.getString("content_type").substringBefore(';'))
        }
    }

    fun metadata(name: String): Asset {
        val a = assets[name] ?: throw UpdateError("incompatible")
        ensure(a.type == "application/octet-stream" ||
            (name == MANIFEST && a.type == "application/json") ||
            (name == "$MANIFEST.sig" && a.type == "application/pgp-signature"))
        return a
    }

    fun select(manifest: JSONObject, installed: Installed, supported: List<String>): Candidate {
        ensure(manifest.getString("packageName") == APP_ID && manifest.getString("version") == version)
        ensure(compareVersions(version, installed.version) > 0)
        val minimum = if (manifest.has("minimumSupportedVersionCode")) manifest.number("minimumSupportedVersionCode") else 0
        val critical = manifest.optBoolean("critical", false)
        val entries = manifest.getJSONArray("assets")
        val options = mutableMapOf<String, Candidate>()
        for (i in 0 until entries.length()) {
            val entry = entries.getJSONObject(i)
            val abi = entry.getString("abi")
            ensure(abi in listOf("arm64-v8a", "armeabi-v7a", "x86_64", "universal"))
            ensure(abi !in options)
            val name = "Muses-v$version-$abi.apk"
            ensure(entry.getString("fileName") == name)
            val code = entry.number("versionCode")
            ensure(code in 1..2100000000L && minimum in 0..code)
            val sha = entry.getString("sha256")
            ensure(sha.matches(Regex("[a-f0-9]{64}")))
            val abis = entry.getJSONArray("supportedAbis")
            val targets = List(abis.length()) { abis.getString(it) }
            ensure(targets.isNotEmpty() && (abi == "universal" || targets == listOf(abi)))
            val asset = assets[name] ?: continue
            ensure(asset.type in listOf(APK, "application/octet-stream"))
            ensure(asset.size in 1..1073741824L && entry.number("size") == asset.size)
            if (code > installed.code && supported.any { it in targets }) {
                options[abi] = Candidate(version, code, abi, asset, sha, minimum, critical)
            }
        }
        return (supported + "universal").firstNotNullOfOrNull { options[it] }
            ?: throw UpdateError("incompatible")
    }
}

internal fun validateArchive(
    target: Candidate, installed: Installed, id: String, name: String?, code: Long,
    signer: String, debuggable: Boolean, abis: Set<String>, supported: List<String>,
) {
    ensure(id == APP_ID && !debuggable && name == target.version && code == target.code)
    ensure(code > installed.code && compareVersions(target.version, installed.version) > 0)
    ensure(signer == CERT && installed.certificate.digest() == CERT, "signature")
    ensure(supported.any { it in abis } && (target.abi == "universal" || abis == setOf(target.abi)), "incompatible")
}

internal fun copyVerified(
    stream: InputStream, temp: File, expected: Candidate, free: Long,
    cancelled: () -> Boolean, progress: (Long) -> Unit,
) {
    ensure(free > expected.asset.size + 16L * 1024 * 1024, "storage")
    val digest = MessageDigest.getInstance("SHA-256")
    var total = 0L
    try {
        temp.outputStream().use { out ->
            val buffer = ByteArray(65536)
            while (true) {
                ensure(!cancelled(), "cancelled")
                val count = stream.read(buffer)
                if (count < 0) break
                total += count
                ensure(total <= expected.asset.size)
                out.write(buffer, 0, count)
                digest.update(buffer, 0, count)
                progress(total)
            }
            out.fd.sync()
        }
        ensure(total == expected.asset.size, "network")
        ensure(digest.digest().hex() == expected.sha)
    } catch (e: Exception) {
        temp.delete()
        throw e
    }
}

internal fun archiveAbis(file: File): Set<String> = ZipFile(file).use { zip ->
    zip.entries().asSequence().map { it.name }.filter {
        it.startsWith("lib/") && it.endsWith("/libapp.so")
    }.map { it.split('/')[1] }.toSet()
}
