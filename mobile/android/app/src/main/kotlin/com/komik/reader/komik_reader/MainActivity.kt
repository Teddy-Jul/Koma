package com.komik.reader.komik_reader

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQ_PICK_FOLDER = 9101
        private const val REQ_PICK_BACKUP_FILE = 9102
    }

    private var pendingBackupResult: MethodChannel.Result? = null
    private var pendingRequestCode: Int = 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koma/cookies")
            .setMethodCallHandler { call, result ->
                if (call.method == "getCookies") {
                    val url = call.argument<String>("url")
                    val parsed = if (url != null) Uri.parse(url) else null
                    val scheme = parsed?.scheme?.lowercase()
                    if (parsed != null && (scheme == "http" || scheme == "https") && !parsed.host.isNullOrEmpty()) {
                        CookieManager.getInstance().flush()
                        val cookie = CookieManager.getInstance().getCookie(url)
                        result.success(cookie ?: "")
                    } else {
                        result.success("")
                    }
                } else if (call.method == "clearCookies") {
                    CookieManager.getInstance().removeAllCookies { _ ->
                        CookieManager.getInstance().flush()
                        result.success(true)
                    }
                } else if (call.method == "clearCookiesExcept") {
                    val clearUrls = call.argument<List<String>>("clearUrls") ?: emptyList()
                    val keepUrls = call.argument<List<String>>("keepUrls") ?: emptyList()
                    val cm = CookieManager.getInstance()
                    val kept = mutableListOf<Pair<String, String>>()
                    for (url in keepUrls) {
                        val parsed = Uri.parse(url)
                        val scheme = parsed.scheme?.lowercase()
                        val host = parsed.host?.lowercase()
                        if ((scheme == "http" || scheme == "https") && !host.isNullOrEmpty()) {
                            val origin = "$scheme://$host"
                            val cookie = cm.getCookie(origin) ?: cm.getCookie(url)
                            if (!cookie.isNullOrEmpty()) {
                                kept.add(origin to cookie)
                            }
                        }
                    }
                    for (url in clearUrls) {
                        val parsed = Uri.parse(url)
                        val scheme = parsed.scheme?.lowercase()
                        val host = parsed.host?.lowercase()
                        if ((scheme == "http" || scheme == "https") && !host.isNullOrEmpty()) {
                            android.webkit.WebStorage.getInstance().deleteOrigin("$scheme://$host")
                        }
                    }
                    cm.removeAllCookies { _ ->
                        for ((origin, raw) in kept) {
                            for (entry in raw.split(';')) {
                                val trimmed = entry.trim()
                                if (trimmed.contains('=')) {
                                    cm.setCookie(origin, "$trimmed; Path=/; Secure")
                                }
                            }
                        }
                        cm.flush()
                        result.success(true)
                    }
                } else if (call.method == "clearCookiesForUrl") {
                    val url = call.argument<String>("url")
                    val parsed = if (url != null) Uri.parse(url) else null
                    val scheme = parsed?.scheme?.lowercase()
                    val host = parsed?.host?.lowercase()
                    if (parsed != null && (scheme == "http" || scheme == "https") && !host.isNullOrEmpty()) {
                        val cm = CookieManager.getInstance()
                        val parts = host.split('.')
                        val rootDomain = if (parts.size >= 2) {
                            "${parts[parts.size - 2]}.${parts[parts.size - 1]}"
                        } else {
                            host
                        }
                        val origins = linkedSetOf(
                            "$scheme://$host",
                            "https://$host",
                            "https://$rootDomain",
                            "https://www.$rootDomain"
                        )
                        val cookieNames = linkedSetOf(
                            "cf_clearance",
                            "__cf_bm",
                            "__cflb",
                            "cf_chl_2",
                            "cf_chl_prog",
                            "cf_chl_rc_m"
                        )
                        val rawCandidates = listOfNotNull(
                            cm.getCookie(url),
                            *origins.map { cm.getCookie(it) }.toTypedArray()
                        )
                        for (raw in rawCandidates) {
                            for (entry in raw.split(';')) {
                                val name = entry.substringBefore('=').trim()
                                if (name.isNotEmpty()) cookieNames.add(name)
                            }
                        }
                        val secureAttr = if (scheme == "https") "; Secure" else ""
                        for (origin in origins) {
                            for (name in cookieNames) {
                                cm.setCookie(origin, "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/$secureAttr")
                                cm.setCookie(origin, "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; Domain=$host$secureAttr")
                                cm.setCookie(origin, "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; Domain=.$rootDomain$secureAttr")
                            }
                            android.webkit.WebStorage.getInstance().deleteOrigin(origin)
                        }
                        cm.flush()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koma/security")
            .setMethodCallHandler { call, result ->
                if (call.method == "getOrCreateDbKey") {
                    try {
                        result.success(getOrCreateDbKey())
                    } catch (e: Exception) {
                        result.error("KEYSTORE_ERROR", e.message ?: "Failed to access Keystore", null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koma/backup")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> {
                        if (pendingBackupResult != null) {
                            result.error("BUSY", "Another picker is already open", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupResult = result
                        pendingRequestCode = REQ_PICK_FOLDER
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        startActivityForResult(intent, REQ_PICK_FOLDER)
                    }
                    "writeBackup" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        val fileName = call.argument<String>("fileName")
                        val content = call.argument<String>("content")
                        val maxKeep = call.argument<Int>("maxKeep") ?: 5
                        if (treeUriStr.isNullOrEmpty() || fileName.isNullOrEmpty() || content == null) {
                            result.error("INVALID_ARGS", "Missing treeUri, fileName, or content", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val savedName = writeBackupToTree(
                                Uri.parse(treeUriStr),
                                fileName,
                                content,
                                maxKeep
                            )
                            result.success(savedName)
                        } catch (e: Exception) {
                            result.error("WRITE_FAILED", e.message ?: "Failed to write backup", null)
                        }
                    }
                    "pickBackupFile" -> {
                        if (pendingBackupResult != null) {
                            result.error("BUSY", "Another picker is already open", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupResult = result
                        pendingRequestCode = REQ_PICK_BACKUP_FILE
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("application/json", "text/plain", "application/octet-stream")
                            )
                        }
                        startActivityForResult(intent, REQ_PICK_BACKUP_FILE)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koma/cache")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCacheSizeBytes" -> {
                        result.success(computeDirBytes(cacheDir))
                    }
                    "pruneAppCache" -> {
                        val maxBytes = (call.argument<Number>("maxBytes")?.toLong())
                            ?: (150L * 1024L * 1024L)
                        val targetBytes = (call.argument<Number>("targetBytes")?.toLong())
                            ?: (90L * 1024L * 1024L)
                        result.success(pruneCacheDir(cacheDir, maxBytes, targetBytes))
                    }
                    "clearAppCache" -> {
                        clearDirContents(cacheDir)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_FOLDER || requestCode == REQ_PICK_BACKUP_FILE) {
            val callback = pendingBackupResult
            pendingBackupResult = null
            pendingRequestCode = 0
            if (callback == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }

            val uri = data.data!!
            if (requestCode == REQ_PICK_FOLDER) {
                try {
                    val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    contentResolver.takePersistableUriPermission(uri, flags)
                    val docId = DocumentsContract.getTreeDocumentId(uri)
                    val name = docId.substringAfterLast(':').ifEmpty { docId }
                    callback.success(mapOf("uri" to uri.toString(), "name" to name))
                } catch (e: Exception) {
                    callback.error("PERMISSION_FAILED", e.message ?: "Failed to persist folder access", null)
                }
            } else {
                try {
                    val text = contentResolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use {
                        it.readText()
                    }
                    callback.success(text)
                } catch (e: Exception) {
                    callback.error("READ_FAILED", e.message ?: "Failed to read backup file", null)
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun getOrCreateDbKey(): String {
        val prefs = getSharedPreferences("koma_secure_prefs", Context.MODE_PRIVATE)
        val encB64 = prefs.getString("db_key_enc", null)
        val ivB64 = prefs.getString("db_key_iv", null)

        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val alias = "koma_db_master_key"
        val masterKey = if (keyStore.containsAlias(alias)) {
            keyStore.getKey(alias, null) as SecretKey
        } else {
            val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            kg.init(
                KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            kg.generateKey()
        }

        if (!encB64.isNullOrEmpty() && !ivB64.isNullOrEmpty()) {
            try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, masterKey, GCMParameterSpec(128, Base64.decode(ivB64, Base64.NO_WRAP)))
                val plain = cipher.doFinal(Base64.decode(encB64, Base64.NO_WRAP))
                return String(plain, Charsets.UTF_8)
            } catch (_: Exception) {
                // Regenerate if keystore entry was invalidated.
            }
        }

        val rawBytes = ByteArray(32)
        SecureRandom().nextBytes(rawBytes)
        val dbPassphrase = Base64.encodeToString(rawBytes, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, masterKey)
        val encrypted = cipher.doFinal(dbPassphrase.toByteArray(Charsets.UTF_8))
        prefs.edit()
            .putString("db_key_enc", Base64.encodeToString(encrypted, Base64.NO_WRAP))
            .putString("db_key_iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
            .apply()
        return dbPassphrase
    }

    private fun writeBackupToTree(
        treeUri: Uri,
        fileName: String,
        content: String,
        maxKeep: Int
    ): String {
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)
        val createdUri = DocumentsContract.createDocument(
            contentResolver,
            parentDocUri,
            "application/json",
            fileName
        ) ?: throw IllegalStateException("Could not create backup file in selected folder")

        contentResolver.openOutputStream(createdUri, "wt")?.use { out ->
            out.write(content.toByteArray(Charsets.UTF_8))
            out.flush()
        } ?: throw IllegalStateException("Could not open output stream for backup file")

        pruneOldBackups(treeUri, treeDocId, maxKeep)
        return fileName
    }

    private fun pruneOldBackups(treeUri: Uri, treeDocId: String, maxKeep: Int) {
        if (maxKeep <= 0) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        val backups = mutableListOf<Pair<String, Long>>()
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else continue
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else ""
                val modified = if (modIdx >= 0) cursor.getLong(modIdx) else 0L
                if (name.startsWith("koma_backup_") && name.endsWith(".json")) {
                    backups.add(docId to modified)
                }
            }
        }
        if (backups.size <= maxKeep) return
        backups.sortByDescending { it.second }
        for ((docId, _) in backups.drop(maxKeep)) {
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
            try {
                DocumentsContract.deleteDocument(contentResolver, docUri)
            } catch (_: Exception) {
                // Ignore prune failure for individual files.
            }
        }
    }

    private fun collectFiles(dir: java.io.File): MutableList<java.io.File> {
        val out = mutableListOf<java.io.File>()
        val children = dir.listFiles() ?: return out
        for (child in children) {
            if (child.isDirectory) {
                out.addAll(collectFiles(child))
            } else {
                out.add(child)
            }
        }
        return out
    }

    private fun computeDirBytes(dir: java.io.File): Long {
        var total = 0L
        for (f in collectFiles(dir)) {
            total += f.length()
        }
        return total
    }

    private fun pruneCacheDir(dir: java.io.File, maxBytes: Long, targetBytes: Long): Long {
        val files = collectFiles(dir)
        var total = files.sumOf { it.length() }
        if (total <= maxBytes) return total
        files.sortBy { it.lastModified() }
        for (file in files) {
            if (total <= targetBytes) break
            val size = file.length()
            if (try { file.delete() } catch (_: Exception) { false }) {
                total -= size
            }
        }
        return total
    }

    private fun clearDirContents(dir: java.io.File) {
        val children = dir.listFiles() ?: return
        for (child in children) {
            try {
                if (child.isDirectory) {
                    clearDirContents(child)
                    child.delete()
                } else {
                    child.delete()
                }
            } catch (_: Exception) {
                // Ignore individual locked cache files.
            }
        }
    }
}
