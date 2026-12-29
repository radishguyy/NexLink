package com.nexlink.camera

import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer

data class CameraBinaryFrame(
    val flags: Byte,
    val ptsUs: Long,
    val payload: ByteArray
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is CameraBinaryFrame) return false
        return flags == other.flags && ptsUs == other.ptsUs && payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int {
        var result = flags.toInt()
        result = 31 * result + ptsUs.hashCode()
        result = 31 * result + payload.contentHashCode()
        return result
    }
}

/**
 * Pure binary camera frame codec (`[4B len][1B flags][8B ptsUs][H.264 Annex-B]`)
 * matching macOS `CameraFrameCodec` byte-for-byte.
 */
object CameraStreamCodec {
    const val HEADER_BYTES = 13
    const val MAX_PAYLOAD_BYTES = 2_097_152 // 2 MiB
    const val FLAG_CODEC_CONFIG: Byte = 1
    const val FLAG_KEY_FRAME: Byte = 2

    fun encodeFrame(flags: Byte, ptsUs: Long, payload: ByteArray): ByteArray {
        require(payload.isNotEmpty()) { "Camera media frame payload cannot be empty." }
        require(payload.size <= MAX_PAYLOAD_BYTES) {
            "Camera media frame (${payload.size} bytes) exceeds max limit ($MAX_PAYLOAD_BYTES)."
        }
        val out = ByteArray(HEADER_BYTES + payload.size)
        val buf = ByteBuffer.wrap(out)
        buf.putInt(payload.size)
        buf.put(flags)
        buf.putLong(ptsUs)
        System.arraycopy(payload, 0, out, HEADER_BYTES, payload.size)
        return out
    }

    @Throws(IOException::class)
    fun writeFrame(output: OutputStream, flags: Byte, ptsUs: Long, payload: ByteArray) {
        output.write(encodeFrame(flags, ptsUs, payload))
        output.flush()
    }

    @Throws(IOException::class)
    fun readFrame(input: InputStream): CameraBinaryFrame? {
        val header = ByteArray(HEADER_BYTES)
        val first = input.read(header, 0, 1)
        if (first == -1) return null
        readFully(input, header, 1, HEADER_BYTES - 1)

        val buf = ByteBuffer.wrap(header)
        val length = buf.int
        val flags = buf.get()
        val ptsUs = buf.long

        if (length <= 0 || length > MAX_PAYLOAD_BYTES) {
            throw IOException("Invalid camera frame length: $length")
        }
        val payload = ByteArray(length)
        readFully(input, payload, 0, length)
        return CameraBinaryFrame(flags = flags, ptsUs = ptsUs, payload = payload)
    }

    @Throws(IOException::class)
    private fun readFully(input: InputStream, buffer: ByteArray, offset: Int, count: Int) {
        var readSoFar = 0
        while (readSoFar < count) {
            val n = input.read(buffer, offset + readSoFar, count - readSoFar)
            if (n < 0) throw EOFException("Camera media stream ended mid-frame.")
            readSoFar += n
        }
    }
}
