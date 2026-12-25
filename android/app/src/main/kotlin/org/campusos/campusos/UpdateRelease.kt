package org.campusos.campusos

import android.content.Context
import android.content.pm.PackageManager
import android.net.Network
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.ByteArrayOutputStream
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

private const val repo = "y521188/CampusOS"

internal class UpdateRelease(val version: String, val notes: String, val name: String,
                             val tag: String, val size: Long, val hash: String) {
    fun download(wifi: Network?, target: File, progress: (Int) -> Unit) {
        var url = URL("https://github.com/$repo/releases/download/$tag/$name")
        repeat(4) {
            val c = connect(url, wifi)
            try {
                if (c.responseCode == 200) {
                    var bytes = 0L
                    c.inputStream.use { input ->
                        target.outputStream().use { output ->
                            input.chunks(900) { buffer, n ->
                                bytes += n
                                require(bytes <= size)
                                progress((bytes * 100 / size).toInt())
                                output.write(buffer, 0, n)
                            }
                        }
                    }
                    require(bytes == size)
                    return
                }
                require(c.responseCode in listOf(301, 302, 303, 307, 308))
                url = URL(c.getHeaderField("Location"))
                require(trustedAsset(url))
            } finally { c.disconnect() }
        }
        error("redirects")
    }

    @Suppress("DEPRECATION")
    fun verify(app: Context, file: File) {
        require(file.length() == size)
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input -> input.chunks(120) { b, n -> digest.update(b, 0, n) } }
        require(digest.digest().joinToString("") { "%02x".format(it) } == hash)
        val pm = app.packageManager
        val modern = Build.VERSION.SDK_INT >= 28
        val flags = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val installed = pm.getPackageInfo(app.packageName, flags)
        val apk = requireNotNull(pm.getPackageArchiveInfo(file.path, flags))
        require(apk.packageName == app.packageName && apk.versionName == version)
        if (modern) {
            require(apk.longVersionCode > installed.longVersionCode)
            val signers = installed.signingInfo?.apkContentsSigners
            require(!signers.isNullOrEmpty() && signers.toSet() == apk.signingInfo?.apkContentsSigners?.toSet())
        } else {
            require(apk.versionCode > installed.versionCode)
            val signers = installed.signatures
            require(!signers.isNullOrEmpty() && signers.toSet() == apk.signatures?.toSet())
        }
    }
}

private inline fun InputStream.chunks(seconds: Int, read: (ByteArray, Int) -> Unit) {
    val b = ByteArray(65536)
    val start = System.nanoTime()
    while (true) {
        check(System.nanoTime() - start < seconds * 1_000_000_000L)
        val n = read(b)
        if (n < 0) return
        read(b, n)
    }
}

private fun connect(url: URL, wifi: Network?) =
    ((wifi?.openConnection(url) ?: url.openConnection()) as HttpsURLConnection).apply {
        instanceFollowRedirects = false
        connectTimeout = 10000
        readTimeout = 20000
        useCaches = false
        setRequestProperty("User-Agent", "CampusOS-Android")
    }

internal fun latestRelease(): String {
    val c = connect(URL("https://api.github.com/repos/$repo/releases/latest"), null)
    try {
        if (c.responseCode == 404) return ""
        require(c.responseCode == 200)
        val out = ByteArrayOutputStream()
        c.inputStream.use { input ->
            input.chunks(30) { b, n ->
                require(out.size() + n <= 512 * 1024)
                out.write(b, 0, n)
            }
        }
        return out.toString("UTF-8")
    } finally { c.disconnect() }
}

internal fun parseRelease(body: String, current: String): UpdateRelease? {
    if (body.isEmpty()) return null
    val json = JSONObject(body)
    require(!json.getBoolean("prerelease") && !json.getBoolean("draft"))
    val tag = json.getString("tag_name")
    val version = tag.removePrefix("v")
    if (!newer(version, current)) return null
    val assets = json.getJSONArray("assets")
    val apk = (0 until assets.length()).map { assets.getJSONObject(it) }.single {
        it.getString("state") == "uploaded" && it.getString("name") in
            listOf("app-release.apk", "CampusOS.apk", "CampusOS-$version.apk", "CampusOS-v$version.apk")
    }
    val size = apk.getLong("size")
    val digest = apk.getString("digest")
    require(size in 1..536870912L && digest.matches(Regex("sha256:[a-f0-9]{64}")))
    val notes = if (json.isNull("body")) "" else json.getString("body").take(4000)
    return UpdateRelease(version, notes, apk.getString("name"),
        tag, size, digest.substringAfter(':'))
}
