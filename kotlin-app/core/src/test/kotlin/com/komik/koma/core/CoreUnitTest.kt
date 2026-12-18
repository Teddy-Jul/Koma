package com.komik.koma.core

import com.komik.koma.core.data.AppLogger
import com.komik.koma.core.ext.ExtensionRepoService
import com.komik.koma.core.security.SecurityGuard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream

class CoreUnitTest {
    @Test
    fun securityGuardBlocksSsrfAndInvalidApk() {
        val blocked = listOf(
            "http://localhost:8080/a",
            "http://127.0.0.1/b",
            "http://192.168.1.5/c",
            "http://10.0.0.1/d",
            "file:///etc/passwd",
        )
        for (url in blocked) {
            var threw = false
            try {
                SecurityGuard.validateExternalUrl(url)
            } catch (_: Throwable) {
                threw = true
            }
            assertTrue("Expected SSRF block for $url", threw)
        }
        assertEquals("https://example.com/manga", SecurityGuard.validateExternalUrl("https://example.com/manga").toString())
        assertFalse(SecurityGuard.isValidApkArchive("<html>not apk</html>".toByteArray()))
        assertTrue(SecurityGuard.isValidApkArchive(byteArrayOf(0x50, 0x4B, 0x03, 0x04)))
    }

    @Test
    fun appLoggerRedactsSensitiveTokens() {
        val redacted = AppLogger.redact("Failed request Cookie: session=abc123 Authorization: Bearer xyz789")
        assertFalse(redacted.contains("abc123"))
        assertFalse(redacted.contains("xyz789"))
        assertTrue(redacted.contains("[REDACTED]"))
    }

    @Test
    fun parseIndexJsonExtractsMirrorUrlAndApk() {
        val raw = """
            [
              {
                "pkg": "com.ext.sample",
                "apk": "sample-v1.0.apk",
                "version": "1.0",
                "nsfw": 0,
                "sources": [
                  { "id": "123", "name": "Sample", "lang": "en", "baseUrl": "https://a.example.com, https://b.example.com" }
                ]
              }
            ]
        """.trimIndent()
        val list = ExtensionRepoService.parseIndexJson(raw, "https://repo.example.com/repo")
        assertEquals(1, list.size)
        assertEquals("https://a.example.com", list[0].baseUrl)
        assertEquals("https://repo.example.com/repo/apk/sample-v1.0.apk", list[0].apkUrl)
    }

    @Test
    fun parseProtobufIndexUnwrapsNestedApkUrl() {
        fun ld(fn: Int, b: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            out.write((fn shl 3) or 2)
            var len = b.size
            while (true) {
                if ((len and 0x7F.inv()) == 0) {
                    out.write(len)
                    break
                }
                out.write((len and 0x7F) or 0x80)
                len = len ushr 7
            }
            out.write(b)
            return out.toByteArray()
        }

        val apkNested = ld(1, "https://github.com/org/repo/releases/download/1/app.apk".toByteArray())
        val subSource = ByteArrayOutputStream().apply {
            write(ld(2, "Sample".toByteArray()))
            write(ld(3, "en".toByteArray()))
            write(ld(4, "https://sample.example.com".toByteArray()))
        }.toByteArray()
        val ext = ByteArrayOutputStream().apply {
            write(ld(1, "Sample".toByteArray()))
            write(ld(2, "com.ext.sample".toByteArray()))
            write(ld(3, apkNested))
            write(ld(4, "en".toByteArray()))
            write(ld(6, "1.2.0".toByteArray()))
            write(ld(8, subSource))
        }.toByteArray()
        val gzipped = ByteArrayOutputStream().apply {
            GZIPOutputStream(this).use { it.write(ld(1, ext)) }
        }.toByteArray()

        val parsed = ExtensionRepoService.parseProtobufIndex(gzipped, "https://repo.example.com")
        assertEquals(1, parsed.size)
        assertEquals("https://github.com/org/repo/releases/download/1/app.apk", parsed[0].apkUrl)
    }
}
