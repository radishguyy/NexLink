package com.nexlink.transport

import org.json.JSONArray
import org.json.JSONObject
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets

/**
 * 4-byte big-endian length-prefixed framing matching macOS `SessionFrameCodec`.
 */
object SessionFrameCodec {
    const val HEADER_BYTES = 4
    const val MAX_PAYLOAD_BYTES = 1_048_576 // 1 MiB

    fun encodeFrame(payload: ByteArray): ByteArray {
        require(payload.isNotEmpty()) { "Session frame payload cannot be empty." }
        require(payload.size <= MAX_PAYLOAD_BYTES) {
            "Session frame size (${payload.size}) exceeds max limit ($MAX_PAYLOAD_BYTES)."
        }
        val out = ByteArray(HEADER_BYTES + payload.size)
        ByteBuffer.wrap(out, 0, HEADER_BYTES).putInt(payload.size)
        System.arraycopy(payload, 0, out, HEADER_BYTES, payload.size)
        return out
    }

    @Throws(IOException::class)
    fun writeFrame(output: OutputStream, payload: ByteArray) {
        val frame = encodeFrame(payload)
        output.write(frame)
        output.flush()
    }

    @Throws(IOException::class)
    fun readFrame(input: InputStream): ByteArray? {
        val header = ByteArray(HEADER_BYTES)
        val firstRead = input.read(header, 0, 1)
        if (firstRead == -1) return null
        readFully(input, header, 1, HEADER_BYTES - 1)

        val length = ByteBuffer.wrap(header).int
        if (length <= 0 || length > MAX_PAYLOAD_BYTES) {
            throw IOException("Invalid session frame length: $length")
        }

        val payload = ByteArray(length)
        readFully(input, payload, 0, length)
        return payload
    }

    @Throws(IOException::class)
    fun writeJson(output: OutputStream, json: JSONObject) {
        writeFrame(output, json.toString().toByteArray(StandardCharsets.UTF_8))
    }

    @Throws(IOException::class)
    fun readJson(input: InputStream): JSONObject? {
        val payload = readFrame(input) ?: return null
        return JSONObject(String(payload, StandardCharsets.UTF_8))
    }

    fun buildEnvelope(type: String, block: JSONObject.() -> Unit = {}): JSONObject {
        return JSONObject().apply {
            put("version", 1)
            put("type", type)
            block()
        }
    }

    fun jsonArrayOf(vararg items: String): JSONArray {
        return JSONArray().apply { items.forEach { put(it) } }
    }

    @Throws(IOException::class)
    private fun readFully(input: InputStream, buffer: ByteArray, offset: Int, count: Int) {
        var readSoFar = 0
        while (readSoFar < count) {
            val n = input.read(buffer, offset + readSoFar, count - readSoFar)
            if (n < 0) throw EOFException("Stream ended mid-frame.")
            readSoFar += n
        }
    }
}
