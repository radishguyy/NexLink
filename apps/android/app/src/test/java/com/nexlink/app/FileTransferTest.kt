package com.nexlink.app

import com.nexlink.security.PairingCrypto
import com.nexlink.transfer.FileNameSanitizer
import com.nexlink.transfer.FileTransferEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream

class FileTransferTest {
    @Test
    fun fileNameSanitizerMatchesMacOSParityRules() {
        assertEquals("passwd", FileNameSanitizer.sanitize("../../etc/passwd"))
        assertEquals("secret.pdf", FileNameSanitizer.sanitize("C:\\Users\\Alice\\..\\secret.pdf"))
        assertEquals("hidden.txt", FileNameSanitizer.sanitize("...hidden.txt"))
        assertEquals("report2026final.pdf", FileNameSanitizer.sanitize("report:2026*final?.pdf"))
        assertEquals("helloworld.png", FileNameSanitizer.sanitize("hello\u0000world\n.png"))
        assertEquals("nexlink-file", FileNameSanitizer.sanitize("   /..   "))

        val longName = "a".repeat(220) + ".jpg"
        val sanitized = FileNameSanitizer.sanitize(longName)
        assertTrue(sanitized.length <= FileNameSanitizer.MAX_LENGTH)
        assertTrue(sanitized.endsWith(".jpg"))
    }

    @Test
    fun streamingSha256MatchesMemoryDigestAcrossMultipleChunks() {
        val payload = ByteArray(200_000) { i -> (i % 251).toByte() }
        val (streamHash, size) = FileTransferEngine.computeStreamSha256AndSize(ByteArrayInputStream(payload))
        assertEquals(200_000L, size)
        assertEquals(PairingCrypto.sha256Hex(payload), streamHash)
    }
}
