package com.komik.reader.komik_reader

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
}
