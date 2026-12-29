package com.nexlink.app

import com.nexlink.camera.CameraBinaryFrame
import com.nexlink.camera.CameraStreamCodec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

class CameraStreamCodecTest {
    @Test
    fun binaryFrameRoundTripsConfigAndKeyframeMatchingSwiftHeader() {
        val spsPps = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E)
        val idr = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x84.toByte(), 0x01, 0x02)

        val out = ByteArrayOutputStream()
        CameraStreamCodec.writeFrame(out, CameraStreamCodec.FLAG_CODEC_CONFIG, 0L, spsPps)
        CameraStreamCodec.writeFrame(out, CameraStreamCodec.FLAG_KEY_FRAME, 33_333L, idr)

        val raw = out.toByteArray()
        // Verify exact 13-byte header layout matches Swift CameraFrameCodec.
        val firstHeader = ByteBuffer.wrap(raw, 0, CameraStreamCodec.HEADER_BYTES)
        assertEquals(spsPps.size, firstHeader.int)
        assertEquals(CameraStreamCodec.FLAG_CODEC_CONFIG, firstHeader.get())
        assertEquals(0L, firstHeader.long)

        val input = ByteArrayInputStream(raw)
        assertEquals(CameraBinaryFrame(CameraStreamCodec.FLAG_CODEC_CONFIG, 0L, spsPps), CameraStreamCodec.readFrame(input))
        assertEquals(CameraBinaryFrame(CameraStreamCodec.FLAG_KEY_FRAME, 33_333L, idr), CameraStreamCodec.readFrame(input))
        assertNull(CameraStreamCodec.readFrame(input))
    }

    @Test
    fun rejectsOversizedCameraFrameHeader() {
        val badHeader = ByteBuffer.allocate(CameraStreamCodec.HEADER_BYTES)
            .putInt(CameraStreamCodec.MAX_PAYLOAD_BYTES + 1)
            .put(0.toByte())
            .putLong(0L)
            .array()
        var threw = false
        try {
            CameraStreamCodec.readFrame(ByteArrayInputStream(badHeader))
        } catch (_: IOException) {
            threw = true
        }
        assertTrue("Expected IOException for oversized camera frame", threw)
    }
}
