package com.komik.koma.core.ext

import com.komik.koma.core.model.RepoExtensionEntry
import com.komik.koma.core.security.SecurityGuard
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.ByteArrayInputStream
import java.util.zip.GZIPInputStream

object ExtensionRepoService {
    private val json = Json { ignoreUnknownKeys = true }

    fun fetchIndex(client: OkHttpClient, repoUrl: String, depth: Int = 0): List<RepoExtensionEntry> {
        require(depth <= 2) { "Too many repo redirects" }
        val clean = repoUrl.trim().trimEnd('/')
        val fullUrl = if (clean.contains("://")) clean else "https://$clean"
        SecurityGuard.validateExternalUrl(fullUrl)

        val candidates = if (fullUrl.lowercase().endsWith(".pb") || fullUrl.lowercase().endsWith(".json")) {
            listOf(fullUrl)
        } else {
            listOf("$fullUrl/index.pb", "$fullUrl/index.min.json", "$fullUrl/index.json", "$fullUrl/repo.json")
        }

        var lastErr: Throwable? = null
        for (candidate in candidates) {
            try {
                val uri = SecurityGuard.validateExternalUrl(candidate)
                val req = Request.Builder()
                    .url(uri.toString())
                    .header("Accept", "application/json, application/octet-stream, */*")
                    .build()
                client.newCall(req).execute().use { res ->
                    if (!res.isSuccessful) {
                        lastErr = RuntimeException("HTTP ${res.code}")
                        return@use
                    }
                    val bytes = res.body.bytes()
                    if (bytes.size > SecurityGuard.MAX_INDEX_BYTES) {
                        throw IllegalArgumentException("Index exceeds 5 MB limit")
                    }
                    val repoBase = if (candidate.lowercase().endsWith(".pb") || candidate.lowercase().endsWith(".json")) {
                        candidate.substringBeforeLast('/')
                    } else {
                        fullUrl
                    }
                    if (candidate.lowercase().endsWith(".pb") ||
                        (bytes.size >= 2 && bytes[0] == 0x1F.toByte() && bytes[1] == 0x8B.toByte())
                    ) {
                        return parseProtobufIndex(bytes, repoBase)
                    }
                    val text = bytes.toString(Charsets.UTF_8).trimStart()
                    if (text.startsWith("{")) {
                        val obj = json.parseToJsonElement(text).jsonObject
                        val nextUrl = obj["index_v2"]?.jsonPrimitive?.content
                        if (!nextUrl.isNullOrBlank()) {
                            return fetchIndex(client, nextUrl, depth + 1)
                        }
                    }
                    return parseIndexJson(text, repoBase)
                }
            } catch (t: Throwable) {
                lastErr = t
            }
        }
        throw lastErr ?: IllegalStateException("Could not load repository index")
    }

    fun parseIndexJson(raw: String, repoBaseUrl: String? = null): List<RepoExtensionEntry> {
        val elem = json.parseToJsonElement(raw)
        val arr: JsonArray = when (elem) {
            is JsonArray -> elem
            is JsonObject -> (elem["extensions"] ?: elem["sources"])?.jsonArray ?: JsonArray(emptyList())
            else -> JsonArray(emptyList())
        }
        val out = mutableListOf<RepoExtensionEntry>()
        val seen = HashSet<String>()
        val cleanRepo = repoBaseUrl?.trimEnd('/')

        for (item in arr.take(3000)) {
            val map = item as? JsonObject ?: continue
            val pkg = map["pkg"]?.jsonPrimitive?.content?.trim().orEmpty()
            val apkName = map["apk"]?.jsonPrimitive?.content?.trim().orEmpty()
            val version = map["version"]?.jsonPrimitive?.content?.trim().orEmpty().ifEmpty { "1.0.0" }
            val nsfw = (map["nsfw"]?.jsonPrimitive?.intOrNull ?: 0) != 0 ||
                (map["nsfw"]?.jsonPrimitive?.booleanOrNull == true)
            val iconUrl = resolveIconUrl(cleanRepo, pkg)
            val apkUrl = resolveApkUrl(cleanRepo, apkName)

            val sources = map["sources"] as? JsonArray ?: continue
            for (sub in sources.take(25)) {
                val subObj = sub as? JsonObject ?: continue
                val srcId = subObj["id"]?.jsonPrimitive?.content?.trim().orEmpty()
                val srcName = subObj["name"]?.jsonPrimitive?.content?.trim().orEmpty()
                val rawBase = (subObj["baseUrl"] ?: subObj["base_url"])?.jsonPrimitive?.content?.trim().orEmpty()
                val firstBase = rawBase.split(',').first().trim()
                val lang = (subObj["lang"] ?: map["lang"])?.jsonPrimitive?.content?.trim()?.lowercase().orEmpty().ifEmpty { "en" }
                if (srcName.isEmpty() || firstBase.isEmpty()) continue
                val validatedBase = try {
                    SecurityGuard.validateExternalUrl(firstBase.trimEnd('/')).toString()
                } catch (_: Throwable) {
                    continue
                }
                val id = if (srcId.isNotEmpty()) "ext_$srcId" else "ext_${pkg}_$lang"
                if (!seen.add(id)) continue
                out.add(
                    RepoExtensionEntry(
                        id = id,
                        rawSourceId = srcId,
                        name = srcName,
                        pkg = pkg,
                        baseUrl = validatedBase,
                        langs = listOf(lang),
                        version = version,
                        iconUrl = iconUrl,
                        apkUrl = apkUrl,
                        nsfw = nsfw,
                    )
                )
            }
        }
        return out
    }

    fun parseProtobufIndex(rawBytes: ByteArray, repoBaseUrl: String? = null): List<RepoExtensionEntry> {
        val bytes = if (rawBytes.size >= 2 && rawBytes[0] == 0x1F.toByte() && rawBytes[1] == 0x8B.toByte()) {
            GZIPInputStream(ByteArrayInputStream(rawBytes)).readBytes()
        } else {
            rawBytes
        }
        val topFields = readProtoFields(bytes)
        val extMessages = mutableListOf<ByteArray>()
        for (tf in topFields) {
            if (tf.fieldNumber == 101 && tf.bytes != null) {
                for (inner in readProtoFields(tf.bytes)) {
                    if (inner.fieldNumber == 1 && inner.bytes != null) extMessages.add(inner.bytes)
                }
            }
        }
        if (extMessages.isEmpty()) {
            for (tf in topFields) {
                if (tf.fieldNumber == 1 && tf.bytes != null) extMessages.add(tf.bytes)
            }
        }

        val cleanRepo = repoBaseUrl?.trimEnd('/')
        val out = mutableListOf<RepoExtensionEntry>()
        val seen = HashSet<String>()

        for (extBytes in extMessages.take(3000)) {
            var extName = ""
            var pkg = ""
            var apkName = ""
            var extLang = "en"
            var version = "1.0.0"
            var nsfw = false
            val subSources = mutableListOf<ByteArray>()

            for (f in readProtoFields(extBytes)) {
                when (f.fieldNumber) {
                    1 -> f.bytes?.let { extName = it.toString(Charsets.UTF_8).trim() }
                    2 -> f.bytes?.let { pkg = it.toString(Charsets.UTF_8).trim() }
                    3 -> f.bytes?.let { raw ->
                        var nestedUrl: String? = null
                        try {
                            for (inner in readProtoFields(raw)) {
                                if (inner.fieldNumber == 1 && inner.bytes != null) {
                                    val candidate = inner.bytes.toString(Charsets.UTF_8).trim()
                                    if (candidate.startsWith("http") || candidate.lowercase().endsWith(".apk")) {
                                        nestedUrl = candidate
                                        break
                                    }
                                }
                            }
                        } catch (_: Throwable) {}
                        apkName = nestedUrl ?: raw.toString(Charsets.UTF_8).trim()
                    }
                    4 -> f.bytes?.let { extLang = it.toString(Charsets.UTF_8).trim() }
                    6 -> f.bytes?.let { version = it.toString(Charsets.UTF_8).trim() }
                    7 -> nsfw = (f.varint ?: 0L) != 0L
                    8 -> f.bytes?.let { subSources.add(it) }
                }
            }

            val iconUrl = resolveIconUrl(cleanRepo, pkg)
            val apkUrl = resolveApkUrl(cleanRepo, apkName)

            val grouped = linkedMapOf<String, MutableEntry>()
            for (srcBytes in subSources) {
                var srcId = ""
                var srcName = ""
                var srcLang = extLang
                var baseUrl = ""
                for (sf in readProtoFields(srcBytes)) {
                    when (sf.fieldNumber) {
                        1 -> srcId = sf.varint?.toString() ?: sf.bytes?.toString(Charsets.UTF_8)?.trim().orEmpty()
                        2 -> sf.bytes?.let { srcName = it.toString(Charsets.UTF_8).trim() }
                        3 -> sf.bytes?.let { srcLang = it.toString(Charsets.UTF_8).trim() }
                        4 -> sf.bytes?.let { baseUrl = it.toString(Charsets.UTF_8).trim() }
                    }
                }
                val resolvedName = srcName.ifEmpty { extName }
                val firstBase = baseUrl.split(',').first().trim()
                if (resolvedName.isEmpty() || firstBase.isEmpty()) continue
                val validatedBase = try {
                    SecurityGuard.validateExternalUrl(firstBase.trimEnd('/')).toString()
                } catch (_: Throwable) {
                    continue
                }
                val lang = srcLang.lowercase().ifEmpty { "en" }
                val key = "${resolvedName.lowercase()}|${validatedBase.lowercase()}"
                val existing = grouped[key]
                if (existing != null) {
                    if (!existing.langs.contains(lang)) existing.langs.add(lang)
                } else {
                    grouped[key] = MutableEntry(
                        id = if (srcId.isNotEmpty()) "ext_$srcId" else "ext_${pkg}_$lang",
                        rawSourceId = srcId,
                        name = resolvedName,
                        baseUrl = validatedBase,
                        langs = mutableListOf(lang),
                    )
                }
            }

            for (g in grouped.values) {
                if (!seen.add(g.id)) continue
                out.add(
                    RepoExtensionEntry(
                        id = g.id,
                        rawSourceId = g.rawSourceId,
                        name = g.name,
                        pkg = pkg,
                        baseUrl = g.baseUrl,
                        langs = g.langs,
                        version = version.ifEmpty { "1.0.0" },
                        iconUrl = iconUrl,
                        apkUrl = apkUrl,
                        nsfw = nsfw,
                    )
                )
            }
        }
        return out
    }

    private data class MutableEntry(
        val id: String,
        val rawSourceId: String,
        val name: String,
        val baseUrl: String,
        val langs: MutableList<String>,
    )

    private fun resolveIconUrl(cleanRepo: String?, pkg: String): String? {
        if (cleanRepo.isNullOrEmpty() || pkg.isEmpty() || pkg.contains("..") || pkg.contains('/')) return null
        return try {
            SecurityGuard.validateExternalUrl("$cleanRepo/icon/$pkg.png").toString()
        } catch (_: Throwable) {
            null
        }
    }

    private fun resolveApkUrl(cleanRepo: String?, apkName: String): String? {
        if (apkName.isEmpty()) return null
        if (apkName.startsWith("http://") || apkName.startsWith("https://")) {
            return try {
                SecurityGuard.validateExternalUrl(apkName).toString()
            } catch (_: Throwable) {
                null
            }
        }
        if (cleanRepo.isNullOrEmpty() ||
            apkName.contains("..") ||
            apkName.startsWith('/') ||
            apkName.contains('\\') ||
            !apkName.lowercase().endsWith(".apk")
        ) {
            return null
        }
        return try {
            SecurityGuard.validateExternalUrl("$cleanRepo/apk/$apkName").toString()
        } catch (_: Throwable) {
            null
        }
    }

    private data class ProtoField(val fieldNumber: Int, val varint: Long? = null, val bytes: ByteArray? = null)

    private fun readProtoFields(data: ByteArray): List<ProtoField> {
        val out = mutableListOf<ProtoField>()
        var pos = 0
        while (pos < data.size) {
            val (tag, nextPos) = readVarint(data, pos)
            pos = nextPos
            val fn = (tag ushr 3).toInt()
            when ((tag and 0x07L).toInt()) {
                0 -> {
                    val (v, p2) = readVarint(data, pos)
                    pos = p2
                    out.add(ProtoField(fn, varint = v))
                }
                1 -> pos += 8
                2 -> {
                    val (len, p2) = readVarint(data, pos)
                    pos = p2
                    val end = (pos + len.toInt()).coerceAtMost(data.size)
                    out.add(ProtoField(fn, bytes = data.copyOfRange(pos, end)))
                    pos = end
                }
                5 -> pos += 4
                else -> break
            }
        }
        return out
    }

    private fun readVarint(data: ByteArray, start: Int): Pair<Long, Int> {
        var result = 0L
        var shift = 0
        var pos = start
        while (pos < data.size) {
            val b = data[pos++].toLong() and 0xFFL
            result = result or ((b and 0x7FL) shl shift)
            if ((b and 0x80L) == 0L) break
            shift += 7
            if (shift > 63) break
        }
        return result to pos
    }
}
