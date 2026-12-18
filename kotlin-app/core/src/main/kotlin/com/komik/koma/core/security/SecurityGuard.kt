package com.komik.koma.core.security

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.URI

/**
 * OWASP A08/A10 URL, SSRF, and payload validation.
 */
object SecurityGuard {
    const val MAX_INDEX_BYTES = 5 * 1024 * 1024
    const val MAX_APK_BYTES = 25 * 1024 * 1024

    fun validateExternalUrl(raw: String): URI {
        val trimmed = raw.trim()
        require(trimmed.isNotEmpty()) { "Empty URL" }
        val uri = URI(trimmed)
        val scheme = uri.scheme?.lowercase() ?: ""
        require(scheme == "http" || scheme == "https") { "Blocked URL scheme: $scheme" }
        val host = uri.host?.lowercase() ?: throw IllegalArgumentException("Missing host")
        require(
            host != "localhost" &&
                !host.endsWith(".local") &&
                !host.endsWith(".internal")
        ) { "Blocked internal host: $host" }
        if (isIpLiteral(host)) {
            val addr = InetAddress.getByName(host)
            require(!isPrivateOrLoopback(addr)) { "Blocked private/loopback IP: $host" }
        }
        return uri
    }

    fun isValidApkArchive(bytes: ByteArray): Boolean {
        return bytes.size in 4..MAX_APK_BYTES &&
            bytes[0] == 0x50.toByte() &&
            bytes[1] == 0x4B.toByte()
    }

    private fun isIpLiteral(host: String): Boolean {
        return host.matches(Regex("""^\d{1,3}(\.\d{1,3}){3}$""")) || host.contains(':')
    }

    private fun isPrivateOrLoopback(addr: InetAddress): Boolean {
        if (addr.isAnyLocalAddress || addr.isLoopbackAddress || addr.isLinkLocalAddress || addr.isSiteLocalAddress) {
            return true
        }
        if (addr is Inet4Address) {
            val b = addr.address
            val b0 = b[0].toInt() and 0xFF
            val b1 = b[1].toInt() and 0xFF
            if (b0 == 10) return true
            if (b0 == 172 && b1 in 16..31) return true
            if (b0 == 192 && b1 == 168) return true
            if (b0 == 169 && b1 == 254) return true
            if (b0 == 100 && b1 in 64..127) return true
            if (b0 == 127 || b0 == 0) return true
        }
        if (addr is Inet6Address) {
            val b0 = addr.address[0].toInt() and 0xFF
            if ((b0 and 0xFE) == 0xFC) return true
        }
        return false
    }
}
