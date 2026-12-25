package org.campusos.campusos

import java.net.URL

internal fun newer(version: String, current: String): Boolean {
    fun parts(s: String): List<Int> {
        require(s.matches(Regex("[0-9]{1,9}([.][0-9]{1,9}){2}")))
        return s.split('.').map(String::toInt)
    }
    val a = parts(version)
    val b = parts(current)
    for (i in a.indices) if (a[i] != b[i]) return a[i] > b[i]
    return false
}

internal fun trustedAsset(url: URL) = url.protocol == "https" && url.userInfo == null &&
    url.port in listOf(-1, 443) && url.host in
    setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com")

internal fun due(now: Long, last: Long) = last == 0L || now < last || now - last >= 120000L
