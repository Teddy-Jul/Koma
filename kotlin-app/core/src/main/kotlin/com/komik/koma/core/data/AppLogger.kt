package com.komik.koma.core.data

import android.util.Log
import com.komik.koma.core.model.LogEntry
import java.util.concurrent.CopyOnWriteArrayList

object AppLogger {
    private val memoryLogs = CopyOnWriteArrayList<LogEntry>()
    private var dbWriter: ((String, String, String) -> Unit)? = null

    fun attachDbWriter(writer: (String, String, String) -> Unit) {
        dbWriter = writer
    }

    fun redact(text: String): String {
        return text
            .replace(Regex("""(?i)\b(bearer)\s+[^\s,;]+"""), "$1 [REDACTED]")
            .replace(Regex("""(?i)(cookie|authorization|token|password|secret)\s*[:=]\s*[^\s,;]+"""), "$1=[REDACTED]")
    }

    fun info(tag: String, msg: String) = log("INFO", tag, msg)
    fun warn(tag: String, msg: String) = log("WARN", tag, msg)
    fun error(tag: String, msg: String) = log("ERROR", tag, msg)

    private fun log(level: String, tag: String, msg: String) {
        val clean = redact(msg)
        try {
            when (level) {
                "ERROR" -> Log.e("Koma/$tag", clean)
                "WARN" -> Log.w("Koma/$tag", clean)
                else -> Log.i("Koma/$tag", clean)
            }
        } catch (_: Throwable) {}
        val entry = LogEntry(
            id = System.nanoTime(),
            level = level,
            tag = tag,
            message = clean,
            createdAt = System.currentTimeMillis(),
        )
        memoryLogs.add(0, entry)
        if (memoryLogs.size > 300) {
            memoryLogs.removeAt(memoryLogs.lastIndex)
        }
        try {
            dbWriter?.invoke(level, tag, clean)
        } catch (_: Throwable) {}
    }

    fun recent(): List<LogEntry> = memoryLogs.toList()

    fun clear() {
        memoryLogs.clear()
    }
}
