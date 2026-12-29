package com.nexlink.transfer

/**
 * Sanitizes untrusted peer filenames to prevent path traversal, hidden-dot spoofing, and invalid characters.
 * Matches macOS `FileNameSanitizer` identically.
 */
object FileNameSanitizer {
    const val MAX_LENGTH = 180
    private val FORBIDDEN = setOf(':', '*', '?', '"', '<', '>', '|')

    fun sanitize(rawName: String): String {
        val unified = rawName.replace('\\', '/')
        val lastComponent = unified.split('/').lastOrNull { it.isNotEmpty() }.orEmpty()

        val filtered = buildString {
            for (ch in lastComponent) {
                val code = ch.code
                if (code >= 0x20 && code != 0x7F && ch !in FORBIDDEN) {
                    append(ch)
                }
            }
        }

        var cleaned = filtered
        while (cleaned.contains("..")) {
            cleaned = cleaned.replace("..", ".")
        }
        cleaned = cleaned.trim().trimStart('.').trim()

        if (cleaned.isEmpty()) {
            return "nexlink-file"
        }

        if (cleaned.length > MAX_LENGTH) {
            val dotIndex = cleaned.lastIndexOf('.')
            if (dotIndex > 0) {
                val ext = cleaned.substring(dotIndex + 1)
                if (ext.isNotEmpty() && ext.length <= 12) {
                    val stemLimit = maxOf(1, MAX_LENGTH - ext.length - 1)
                    val stem = cleaned.substring(0, dotIndex).take(stemLimit)
                    return "$stem.$ext"
                }
            }
            return cleaned.take(MAX_LENGTH)
        }

        return cleaned
    }
}
