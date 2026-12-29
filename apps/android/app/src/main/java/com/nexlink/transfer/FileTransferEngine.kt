package com.nexlink.transfer

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import com.nexlink.security.PairingCrypto
import com.nexlink.transport.SessionFrameCodec
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.Base64
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

enum class AndroidTransferDirection(val label: String) {
    OUTGOING("Sent"),
    INCOMING("Received")
}

sealed interface AndroidTransferState {
    data object Offering : AndroidTransferState
    data object Transferring : AndroidTransferState
    data object Verifying : AndroidTransferState
    data object Completed : AndroidTransferState
    data object Cancelled : AndroidTransferState
    data class Failed(val message: String) : AndroidTransferState

    val isActive: Boolean
        get() = this is Offering || this is Transferring || this is Verifying

    val label: String
        get() = when (this) {
            Offering -> "Offering…"
            Transferring -> "Transferring…"
            Verifying -> "Verifying SHA-256…"
            Completed -> "Verified"
            Cancelled -> "Cancelled"
            is Failed -> "Failed: $message"
        }
}

data class AndroidTransferItem(
    val id: String,
    val fileName: String,
    val sizeBytes: Long,
    val bytesTransferred: Long = 0L,
    val direction: AndroidTransferDirection,
    val state: AndroidTransferState = AndroidTransferState.Offering,
    val savedLocation: String? = null,
    val sha256Hex: String? = null,
    val startedAtMs: Long = System.currentTimeMillis()
) {
    val progress: Float
        get() = when {
            sizeBytes <= 0L -> if (state is AndroidTransferState.Completed) 1f else 0f
            else -> (bytesTransferred.toDouble() / sizeBytes.toDouble()).toFloat().coerceIn(0f, 1f)
        }
}

/**
 * Bidirectional streaming file transfer engine over the authenticated TLS 1.3 session.
 * Uses 64 KiB chunks, incremental SHA-256 verification, temp `.part` writes, and MediaStore.Downloads.
 */
class FileTransferEngine(
    private val context: Context,
    private val sendEnvelope: (JSONObject) -> Boolean,
    private val onTransfersChanged: (List<AndroidTransferItem>) -> Unit
) {
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "nexlink-file-io").apply { isDaemon = true }
    }

    private data class IncomingContext(
        val transferId: String,
        val sanitizedName: String,
        val mimeType: String,
        val expectedSize: Long,
        val offeredSha256: String,
        val tempFile: File,
        val output: FileOutputStream,
        val digest: MessageDigest,
        var bytesWritten: Long = 0L,
        var lastUiUpdateMs: Long = 0L
    )

    private data class OutgoingControl(
        val acceptFuture: CompletableFuture<Boolean> = CompletableFuture(),
        val ackFuture: CompletableFuture<Pair<Boolean, String?>> = CompletableFuture(),
        @Volatile var cancelled: Boolean = false
    )

    private val incomingMap = ConcurrentHashMap<String, IncomingContext>()
    private val outgoingMap = ConcurrentHashMap<String, OutgoingControl>()
    private val transferListLock = Any()
    private val transfers = mutableListOf<AndroidTransferItem>()

    fun handleMessage(msg: JSONObject) {
        val transferId = msg.optString("transferId").trim()
        if (transferId.isEmpty()) return

        when (msg.optString("type")) {
            "file.offer" -> handleIncomingOffer(msg, transferId)
            "file.chunk" -> handleIncomingChunk(msg, transferId)
            "file.complete" -> handleIncomingComplete(msg, transferId)
            "file.accept" -> outgoingMap[transferId]?.acceptFuture?.complete(true)
            "file.reject" -> outgoingMap[transferId]?.acceptFuture?.complete(false)
            "file.ack" -> {
                val verified = msg.optBoolean("verified", false)
                val err = msg.optString("errorMessage").ifEmpty { null }
                outgoingMap[transferId]?.ackFuture?.complete(verified to err)
            }
            "file.cancel" -> {
                outgoingMap[transferId]?.let { ctrl ->
                    ctrl.cancelled = true
                    ctrl.acceptFuture.complete(false)
                    ctrl.ackFuture.complete(false to "Cancelled by Mac.")
                    updateTransfer(transferId) { it.copy(state = AndroidTransferState.Cancelled) }
                }
                if (incomingMap.containsKey(transferId)) {
                    cleanupIncoming(transferId, AndroidTransferState.Cancelled)
                }
            }
        }
    }

    fun sendUri(uri: Uri) {
        val transferId = UUID.randomUUID().toString().lowercase()
        ioExecutor.execute {
            performSendUri(transferId, uri)
        }
    }

    fun cancel(transferId: String) {
        sendEnvelope(
            SessionFrameCodec.buildEnvelope("file.cancel") {
                put("transferId", transferId)
                put("errorMessage", "Cancelled on Android.")
            }
        )
        outgoingMap[transferId]?.let { ctrl ->
            ctrl.cancelled = true
            ctrl.acceptFuture.complete(false)
            ctrl.ackFuture.complete(false to "Cancelled")
            updateTransfer(transferId) { it.copy(state = AndroidTransferState.Cancelled) }
        }
        if (incomingMap.containsKey(transferId)) {
            cleanupIncoming(transferId, AndroidTransferState.Cancelled)
        }
    }

    fun clearCompleted() {
        val snapshot = synchronized(transferListLock) {
            transfers.removeAll { !it.state.isActive }
            transfers.toList()
        }
        onTransfersChanged(snapshot)
    }

    fun onSessionClosed() {
        for (id in incomingMap.keys.toList()) {
            cleanupIncoming(id, AndroidTransferState.Failed("Session disconnected."))
        }
        for ((id, ctrl) in outgoingMap) {
            ctrl.cancelled = true
            ctrl.acceptFuture.complete(false)
            ctrl.ackFuture.complete(false to "Session disconnected.")
            updateTransfer(id) {
                if (it.state.isActive) it.copy(state = AndroidTransferState.Failed("Session disconnected.")) else it
            }
        }
        outgoingMap.clear()
    }

    fun shutdown() {
        onSessionClosed()
        ioExecutor.shutdownNow()
    }

    // MARK: - Outgoing (Android -> Mac)

    private fun performSendUri(transferId: String, uri: Uri) {
        val resolver = context.contentResolver
        val (displayName, queriedSize) = queryUriMetadata(uri)
        val sanitizedName = FileNameSanitizer.sanitize(displayName)
        val mimeType = resolver.getType(uri) ?: "application/octet-stream"

        if (queriedSize > MAX_FILE_SIZE_BYTES) {
            addTransfer(
                AndroidTransferItem(
                    id = transferId,
                    fileName = sanitizedName,
                    sizeBytes = queriedSize,
                    direction = AndroidTransferDirection.OUTGOING,
                    state = AndroidTransferState.Failed("File exceeds 2 GiB limit.")
                )
            )
            return
        }

        val control = OutgoingControl()
        outgoingMap[transferId] = control
        addTransfer(
            AndroidTransferItem(
                id = transferId,
                fileName = sanitizedName,
                sizeBytes = queriedSize,
                direction = AndroidTransferDirection.OUTGOING,
                state = AndroidTransferState.Offering
            )
        )

        try {
            // Pass 1: stream SHA-256 and exact byte count.
            val (sha256Hex, exactSize) = resolver.openInputStream(uri)?.use { stream ->
                computeStreamSha256AndSize(stream)
            } ?: throw IllegalStateException("Unable to read selected file.")

            if (exactSize > MAX_FILE_SIZE_BYTES) {
                throw IllegalStateException("File exceeds 2 GiB limit.")
            }
            if (control.cancelled) {
                updateTransfer(transferId) { it.copy(state = AndroidTransferState.Cancelled) }
                return
            }

            updateTransfer(transferId) { it.copy(sizeBytes = exactSize, sha256Hex = sha256Hex) }

            val offerSent = sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.offer") {
                    put("transferId", transferId)
                    put("fileName", sanitizedName)
                    put("mimeType", mimeType)
                    put("sizeBytes", exactSize)
                    put("sha256Hex", sha256Hex)
                }
            )
            if (!offerSent) throw IllegalStateException("No active TLS session to Mac.")

            val accepted = try {
                control.acceptFuture.get(30, TimeUnit.SECONDS)
            } catch (_: Exception) {
                false
            }
            if (control.cancelled) {
                updateTransfer(transferId) { it.copy(state = AndroidTransferState.Cancelled) }
                return
            }
            if (!accepted) throw IllegalStateException("Transfer rejected or timed out.")

            updateTransfer(transferId) { it.copy(state = AndroidTransferState.Transferring) }

            // Pass 2: stream 64 KiB chunks.
            resolver.openInputStream(uri)?.use { stream ->
                val buffer = ByteArray(CHUNK_SIZE_BYTES)
                var offset = 0L
                var lastUpdateMs = 0L
                while (true) {
                    if (control.cancelled) {
                        updateTransfer(transferId) { it.copy(state = AndroidTransferState.Cancelled) }
                        return
                    }
                    val read = stream.read(buffer)
                    if (read <= 0) break
                    val slice = if (read == buffer.size) buffer else buffer.copyOf(read)
                    val encoded = Base64.getEncoder().encodeToString(slice)
                    val chunkSent = sendEnvelope(
                        SessionFrameCodec.buildEnvelope("file.chunk") {
                            put("transferId", transferId)
                            put("offset", offset)
                            put("chunkBase64", encoded)
                        }
                    )
                    if (!chunkSent) throw IllegalStateException("Connection dropped during transfer.")
                    offset += read
                    val now = System.currentTimeMillis()
                    if (now - lastUpdateMs >= 100L || offset >= exactSize) {
                        lastUpdateMs = now
                        val currentOffset = offset
                        updateTransfer(transferId) { it.copy(bytesTransferred = currentOffset) }
                    }
                }
            } ?: throw IllegalStateException("Unable to reopen selected file.")

            updateTransfer(transferId) {
                it.copy(bytesTransferred = exactSize, state = AndroidTransferState.Verifying)
            }

            val completeSent = sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.complete") {
                    put("transferId", transferId)
                    put("sha256Hex", sha256Hex)
                }
            )
            if (!completeSent) throw IllegalStateException("Connection dropped before completion.")

            val (verified, errorMessage) = try {
                control.ackFuture.get(30, TimeUnit.SECONDS)
            } catch (_: Exception) {
                false to "Timed out waiting for Mac verification."
            }
            if (!verified) {
                throw IllegalStateException(errorMessage ?: "Mac SHA-256 verification failed.")
            }

            updateTransfer(transferId) { it.copy(state = AndroidTransferState.Completed) }
        } catch (ex: Exception) {
            if (!control.cancelled) {
                Log.w(TAG, "Outgoing transfer failed: ${ex.message}")
                updateTransfer(transferId) {
                    it.copy(state = AndroidTransferState.Failed(ex.message ?: "Transfer failed."))
                }
            }
        } finally {
            outgoingMap.remove(transferId)
        }
    }

    // MARK: - Incoming (Mac -> Android)

    private fun handleIncomingOffer(msg: JSONObject, transferId: String) {
        val sanitizedName = FileNameSanitizer.sanitize(msg.optString("fileName", "nexlink-file"))
        val mimeType = msg.optString("mimeType", "application/octet-stream").ifEmpty { "application/octet-stream" }
        val sizeBytes = msg.optLong("sizeBytes", 0L)
        val offeredSha256 = msg.optString("sha256Hex").lowercase()

        if (sizeBytes < 0L || sizeBytes > MAX_FILE_SIZE_BYTES) {
            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.reject") {
                    put("transferId", transferId)
                    put("errorMessage", "File size exceeds 2 GiB safety limit.")
                }
            )
            return
        }

        try {
            val tempDir = File(context.cacheDir, "nexlink_incoming").apply { mkdirs() }
            val tempFile = File(tempDir, "${transferId.take(12)}.nexlink.part")
            val output = FileOutputStream(tempFile)
            val digest = MessageDigest.getInstance("SHA-256")

            incomingMap[transferId] = IncomingContext(
                transferId = transferId,
                sanitizedName = sanitizedName,
                mimeType = mimeType,
                expectedSize = sizeBytes,
                offeredSha256 = offeredSha256,
                tempFile = tempFile,
                output = output,
                digest = digest
            )

            addTransfer(
                AndroidTransferItem(
                    id = transferId,
                    fileName = sanitizedName,
                    sizeBytes = sizeBytes,
                    direction = AndroidTransferDirection.INCOMING,
                    state = AndroidTransferState.Transferring,
                    sha256Hex = offeredSha256.ifEmpty { null }
                )
            )

            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.accept") {
                    put("transferId", transferId)
                }
            )
        } catch (ex: Exception) {
            Log.w(TAG, "Failed to accept incoming offer: ${ex.message}")
            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.reject") {
                    put("transferId", transferId)
                    put("errorMessage", ex.message ?: "Unable to allocate temp file.")
                }
            )
        }
    }

    private fun handleIncomingChunk(msg: JSONObject, transferId: String) {
        val ctx = incomingMap[transferId] ?: return
        val base64 = msg.optString("chunkBase64")
        if (base64.isEmpty()) return

        try {
            val offset = msg.optLong("offset", ctx.bytesWritten)
            if (offset != ctx.bytesWritten) {
                throw IllegalStateException("Offset mismatch (expected ${ctx.bytesWritten}, got $offset).")
            }
            val bytes = Base64.getDecoder().decode(base64)
            ctx.output.write(bytes)
            ctx.digest.update(bytes)
            ctx.bytesWritten += bytes.size

            val now = System.currentTimeMillis()
            if (now - ctx.lastUiUpdateMs >= 100L || ctx.bytesWritten >= ctx.expectedSize) {
                ctx.lastUiUpdateMs = now
                val written = ctx.bytesWritten
                updateTransfer(transferId) { it.copy(bytesTransferred = written) }
            }
        } catch (ex: Exception) {
            cleanupIncoming(transferId, AndroidTransferState.Failed(ex.message ?: "Chunk write failed."))
        }
    }

    private fun handleIncomingComplete(msg: JSONObject, transferId: String) {
        val ctx = incomingMap.remove(transferId) ?: return
        try {
            ctx.output.flush()
            ctx.output.close()
        } catch (_: Exception) {
        }

        val actualSha256 = ctx.digest.digest().joinToString("") { "%02x".format(it) }
        val expectedSha256 = msg.optString("sha256Hex", ctx.offeredSha256).lowercase()
        val hashMatches = expectedSha256.isEmpty() || actualSha256 == expectedSha256
        val sizeMatches = ctx.expectedSize == 0L || ctx.bytesWritten == ctx.expectedSize

        if (!hashMatches || !sizeMatches) {
            ctx.tempFile.delete()
            val reason = "SHA-256 verification failed."
            updateTransfer(transferId) { it.copy(state = AndroidTransferState.Failed(reason)) }
            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.ack") {
                    put("transferId", transferId)
                    put("verified", false)
                    put("errorMessage", reason)
                }
            )
            return
        }

        try {
            val savedPath = publishToDownloads(ctx.tempFile, ctx.sanitizedName, ctx.mimeType)
            ctx.tempFile.delete()
            updateTransfer(transferId) {
                it.copy(
                    bytesTransferred = ctx.bytesWritten,
                    sha256Hex = actualSha256,
                    savedLocation = savedPath,
                    state = AndroidTransferState.Completed
                )
            }
            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.ack") {
                    put("transferId", transferId)
                    put("verified", true)
                    put("sha256Hex", actualSha256)
                }
            )
        } catch (ex: Exception) {
            ctx.tempFile.delete()
            val reason = ex.message ?: "Unable to save file to Downloads/NexLink."
            updateTransfer(transferId) { it.copy(state = AndroidTransferState.Failed(reason)) }
            sendEnvelope(
                SessionFrameCodec.buildEnvelope("file.ack") {
                    put("transferId", transferId)
                    put("verified", false)
                    put("errorMessage", reason)
                }
            )
        }
    }

    private fun publishToDownloads(tempFile: File, fileName: String, mimeType: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/NexLink")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore rejected file insert.")
            try {
                resolver.openOutputStream(uri)?.use { dest ->
                    FileInputStream(tempFile).use { src ->
                        src.copyTo(dest, CHUNK_SIZE_BYTES)
                    }
                } ?: throw IllegalStateException("Unable to open MediaStore output stream.")
                val finalizeValues = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, finalizeValues, null, null)
                return "Downloads/NexLink/$fileName"
            } catch (ex: Exception) {
                resolver.delete(uri, null, null)
                throw ex
            }
        } else {
            val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "NexLink").apply { mkdirs() }
            val dest = uniqueFile(dir, fileName)
            FileInputStream(tempFile).use { src ->
                FileOutputStream(dest).use { out ->
                    src.copyTo(out, CHUNK_SIZE_BYTES)
                }
            }
            return dest.absolutePath
        }
    }

    private fun cleanupIncoming(transferId: String, state: AndroidTransferState) {
        incomingMap.remove(transferId)?.let { ctx ->
            try {
                ctx.output.close()
            } catch (_: Exception) {
            }
            ctx.tempFile.delete()
        }
        updateTransfer(transferId) { it.copy(state = state) }
    }

    private fun queryUriMetadata(uri: Uri): Pair<String, Long> {
        var name = "nexlink-file"
        var size = 0L
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameIdx >= 0) {
                        cursor.getString(nameIdx)?.takeIf { it.isNotBlank() }?.let { name = it }
                    }
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx)
                    }
                }
            }
        return name to size
    }

    private fun addTransfer(item: AndroidTransferItem) {
        val snapshot = synchronized(transferListLock) {
            transfers.add(0, item)
            transfers.toList()
        }
        onTransfersChanged(snapshot)
    }

    private fun updateTransfer(id: String, transform: (AndroidTransferItem) -> AndroidTransferItem) {
        val snapshot = synchronized(transferListLock) {
            val idx = transfers.indexOfFirst { it.id == id }
            if (idx >= 0) {
                transfers[idx] = transform(transfers[idx])
            }
            transfers.toList()
        }
        onTransfersChanged(snapshot)
    }

    companion object {
        private const val TAG = "NexLinkTransfer"
        const val CHUNK_SIZE_BYTES = 65_536
        const val MAX_FILE_SIZE_BYTES = 2L * 1024L * 1024L * 1024L // 2 GiB

        fun computeStreamSha256AndSize(input: InputStream): Pair<String, Long> {
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(CHUNK_SIZE_BYTES)
            var total = 0L
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
                total += read
            }
            val hex = digest.digest().joinToString("") { "%02x".format(it) }
            return hex to total
        }

        private fun uniqueFile(dir: File, preferredName: String): File {
            val base = File(dir, preferredName)
            if (!base.exists()) return base
            val dot = preferredName.lastIndexOf('.')
            val stem = if (dot > 0) preferredName.substring(0, dot) else preferredName
            val ext = if (dot > 0) preferredName.substring(dot) else ""
            for (i in 2..9999) {
                val candidate = File(dir, "$stem ($i)$ext")
                if (!candidate.exists()) return candidate
            }
            return File(dir, "$stem-${UUID.randomUUID().toString().take(6)}$ext")
        }
    }
}
