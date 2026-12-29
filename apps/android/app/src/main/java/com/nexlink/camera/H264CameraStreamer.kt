package com.nexlink.camera

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import com.nexlink.security.KeystoreIdentity
import com.nexlink.transport.SessionFrameCodec
import org.json.JSONObject
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

sealed interface AndroidCameraState {
    data object Idle : AndroidCameraState
    data object Starting : AndroidCameraState
    data class Streaming(val lens: String, val width: Int, val height: Int, val fps: Int) : AndroidCameraState
    data class Error(val message: String) : AndroidCameraState

    val isActive: Boolean
        get() = this is Starting || this is Streaming

    val label: String
        get() = when (this) {
            Idle -> "Stopped"
            Starting -> "Starting camera…"
            is Streaming -> "Streaming (${lens.replaceFirstChar { it.uppercase() }} · ${width}x${height} · ${fps}fps)"
            is Error -> "Error: $message"
        }
}

/**
 * Streams hardware-encoded H.264 video from CameraX directly into MediaCodec's input Surface
 * over a dedicated TLS 1.3 media channel authenticated by a one-time token.
 */
class H264CameraStreamer(
    private val context: Context,
    private val lifecycleOwner: LifecycleOwner,
    private val keystoreIdentity: KeystoreIdentity,
    private val sendControlEnvelope: (JSONObject) -> Boolean,
    private val onStateChanged: (AndroidCameraState) -> Unit,
    private val onCameraActiveChanged: (Boolean) -> Unit
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val secureRandom = SecureRandom()
    private val writeLock = Any()

    private var serverSocket: SSLServerSocket? = null
    private var clientSocket: SSLSocket? = null
    private var clientOutput: OutputStream? = null
    private var mediaExecutor: ExecutorService? = null
    private var encoderExecutor: ExecutorService? = null
    private var cameraProvider: ProcessCameraProvider? = null
    private var activeCamera: Camera? = null
    private var mediaCodec: MediaCodec? = null
    private var encoderSurface: Surface? = null

    @Volatile
    private var running = false
    @Volatile
    private var currentLens = "back"
    @Volatile
    private var currentWidth = 1280
    @Volatile
    private var currentHeight = 720
    @Volatile
    private var currentFps = 30
    @Volatile
    private var currentBitRate = 4_000_000
    @Volatile
    private var currentTorch = false

    fun handleControlMessage(msg: JSONObject) {
        when (msg.optString("type")) {
            "camera.start" -> {
                val lens = msg.optString("cameraLens", "back").ifEmpty { "back" }
                val width = msg.optInt("videoWidth", 1280).coerceIn(320, 1920)
                val height = msg.optInt("videoHeight", 720).coerceIn(240, 1080)
                val fps = msg.optInt("videoFPS", 30).coerceIn(15, 60)
                val bitRate = msg.optInt("videoBitRateBps", 4_000_000).coerceIn(500_000, 12_000_000)
                val torch = msg.optBoolean("torchEnabled", false)
                start(lens, width, height, fps, bitRate, torch)
            }
            "camera.update" -> {
                val newLens = msg.optString("cameraLens", currentLens).ifEmpty { currentLens }
                val newTorch = msg.optBoolean("torchEnabled", currentTorch)
                updateControls(newLens, newTorch)
            }
            "camera.stop" -> stop(notifyMac = false)
        }
    }

    fun start(
        lens: String,
        width: Int,
        height: Int,
        fps: Int,
        bitRateBps: Int,
        torchEnabled: Boolean
    ) {
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) {
            val msg = "Camera permission not granted on Android. Open NexLink on your phone and tap Grant Camera Permission."
            onStateChanged(AndroidCameraState.Error(msg))
            sendControlEnvelope(
                SessionFrameCodec.buildEnvelope("camera.error") {
                    put("errorCode", "camera_permission_denied")
                    put("errorMessage", msg)
                }
            )
            return
        }

        stop(notifyMac = false)

        currentLens = lens
        currentWidth = width
        currentHeight = height
        currentFps = fps
        currentBitRate = bitRateBps
        currentTorch = torchEnabled && lens == "back"

        running = true
        onCameraActiveChanged(true)
        onStateChanged(AndroidCameraState.Starting)

        val tokenBytes = ByteArray(24).also { secureRandom.nextBytes(it) }
        val oneTimeToken = tokenBytes.joinToString("") { "%02x".format(it) }

        val tlsIdentity = try {
            keystoreIdentity.ensureServerIdentity()
        } catch (ex: Exception) {
            failAndStop("TLS identity unavailable: ${ex.message}")
            return
        }

        val server = try {
            (tlsIdentity.sslContext.serverSocketFactory.createServerSocket(0) as SSLServerSocket).apply {
                soTimeout = 12_000
                val supported = supportedProtocols.toSet()
                val preferred = listOf("TLSv1.3", "TLSv1.2").filter { it in supported }
                if (preferred.isNotEmpty()) {
                    enabledProtocols = preferred.toTypedArray()
                }
            }
        } catch (ex: Exception) {
            failAndStop("Failed to bind camera TLS port: ${ex.message}")
            return
        }

        serverSocket = server
        val boundPort = server.localPort

        sendControlEnvelope(
            SessionFrameCodec.buildEnvelope("camera.ready") {
                put("mediaPort", boundPort)
                put("mediaToken", oneTimeToken)
                put("videoWidth", width)
                put("videoHeight", height)
                put("videoFPS", fps)
            }
        )

        val pool = Executors.newSingleThreadExecutor { r ->
            Thread(r, "nexlink-camera-tls").apply { isDaemon = true }
        }
        mediaExecutor = pool
        pool.execute {
            acceptAndStream(server, oneTimeToken)
        }
    }

    private fun updateControls(newLens: String, newTorch: Boolean) {
        if (!running) return
        val lensChanged = newLens != currentLens
        currentLens = newLens
        currentTorch = newTorch && newLens == "back"

        if (lensChanged) {
            mainHandler.post {
                if (running) {
                    teardownEncoderAndCamera()
                    bindCameraAndStartEncoder()
                }
            }
        } else {
            mainHandler.post {
                activeCamera?.cameraControl?.enableTorch(currentTorch)
            }
        }
    }

    fun stop(notifyMac: Boolean = true) {
        val wasRunning = running
        running = false
        if (wasRunning && notifyMac) {
            sendControlEnvelope(SessionFrameCodec.buildEnvelope("camera.stop"))
        }

        mainHandler.post { teardownEncoderAndCamera() }

        synchronized(writeLock) {
            clientOutput = null
        }
        try { clientSocket?.close() } catch (_: Exception) {}
        clientSocket = null
        try { serverSocket?.close() } catch (_: Exception) {}
        serverSocket = null

        encoderExecutor?.shutdownNow()
        encoderExecutor = null
        mediaExecutor?.shutdownNow()
        mediaExecutor = null

        onCameraActiveChanged(false)
        onStateChanged(AndroidCameraState.Idle)
    }

    private fun acceptAndStream(server: SSLServerSocket, expectedToken: String) {
        try {
            val client = server.accept() as SSLSocket
            clientSocket = client
            client.tcpNoDelay = true
            client.soTimeout = 10_000
            client.startHandshake()

            // Verify one-time token frame sent by macOS.
            val tokenBytes = SessionFrameCodec.readFrame(client.inputStream)
            val receivedToken = tokenBytes?.toString(StandardCharsets.UTF_8) ?: ""
            val expectedBytes = expectedToken.toByteArray(StandardCharsets.UTF_8)
            val receivedBytes = receivedToken.toByteArray(StandardCharsets.UTF_8)
            if (!MessageDigest.isEqual(expectedBytes, receivedBytes)) {
                client.close()
                failAndStop("Invalid camera media token.")
                return
            }

            synchronized(writeLock) {
                clientOutput = client.outputStream
            }

            mainHandler.post {
                if (running) {
                    bindCameraAndStartEncoder()
                }
            }
        } catch (ex: Exception) {
            if (running) {
                Log.w(TAG, "Camera media accept failed: ${ex.message}")
                failAndStop("Camera stream connection failed: ${ex.message}")
            }
        }
    }

    private fun bindCameraAndStartEncoder() {
        val providerFuture = ProcessCameraProvider.getInstance(context)
        providerFuture.addListener({
            if (!running) return@addListener
            try {
                val provider = providerFuture.get()
                cameraProvider = provider
                provider.unbindAll()

                val selector = if (currentLens == "front") {
                    CameraSelector.DEFAULT_FRONT_CAMERA
                } else {
                    CameraSelector.DEFAULT_BACK_CAMERA
                }

                val resolutionSelector = ResolutionSelector.Builder()
                    .setResolutionStrategy(
                        ResolutionStrategy(
                            Size(currentWidth, currentHeight),
                            ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER
                        )
                    )
                    .build()

                val preview = Preview.Builder()
                    .setResolutionSelector(resolutionSelector)
                    .build()

                val surfaceExec = ContextCompat.getMainExecutor(context)
                preview.setSurfaceProvider(surfaceExec) { request ->
                    if (!running) {
                        request.willNotProvideSurface()
                        return@setSurfaceProvider
                    }
                    val actualSize = request.resolution
                    try {
                        val surface = startHardwareEncoder(actualSize.width, actualSize.height)
                        request.provideSurface(surface, surfaceExec) {
                            // Surface released when CameraX unbinds.
                        }
                        onStateChanged(
                            AndroidCameraState.Streaming(
                                lens = currentLens,
                                width = actualSize.width,
                                height = actualSize.height,
                                fps = currentFps
                            )
                        )
                    } catch (ex: Exception) {
                        request.willNotProvideSurface()
                        failAndStop("Hardware H.264 encoder failed: ${ex.message}")
                    }
                }

                val camera = provider.bindToLifecycle(lifecycleOwner, selector, preview)
                activeCamera = camera
                if (currentTorch && camera.cameraInfo.hasFlashUnit()) {
                    camera.cameraControl.enableTorch(true)
                }
            } catch (ex: Exception) {
                Log.w(TAG, "CameraX bind failed: ${ex.message}")
                failAndStop("CameraX failed to open $currentLens camera: ${ex.message}")
            }
        }, ContextCompat.getMainExecutor(context))
    }

    private fun startHardwareEncoder(width: Int, height: Int): Surface {
        val alignedW = (width / 16) * 16
        val alignedH = (height / 16) * 16
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, alignedW, alignedH).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, currentBitRate)
            setInteger(MediaFormat.KEY_FRAME_RATE, currentFps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = codec.createInputSurface()
        codec.start()

        mediaCodec = codec
        encoderSurface = inputSurface

        val drainPool = Executors.newSingleThreadExecutor { r ->
            Thread(r, "nexlink-h264-drain").apply { isDaemon = true }
        }
        encoderExecutor?.shutdownNow()
        encoderExecutor = drainPool
        drainPool.execute { drainEncoderLoop(codec) }

        return inputSurface
    }

    private fun drainEncoderLoop(codec: MediaCodec) {
        val bufferInfo = MediaCodec.BufferInfo()
        while (running) {
            val outIndex = try {
                codec.dequeueOutputBuffer(bufferInfo, 25_000)
            } catch (_: Exception) {
                break
            }
            if (outIndex < 0) continue

            try {
                val outBuffer = codec.getOutputBuffer(outIndex)
                if (outBuffer != null && bufferInfo.size > 0) {
                    outBuffer.position(bufferInfo.offset)
                    outBuffer.limit(bufferInfo.offset + bufferInfo.size)
                    val bytes = ByteArray(bufferInfo.size)
                    outBuffer.get(bytes)

                    var flags: Byte = 0
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        flags = (flags.toInt() or CameraStreamCodec.FLAG_CODEC_CONFIG.toInt()).toByte()
                    }
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0) {
                        flags = (flags.toInt() or CameraStreamCodec.FLAG_KEY_FRAME.toInt()).toByte()
                    }

                    val written = synchronized(writeLock) {
                        val out = clientOutput
                        if (out == null) {
                            false
                        } else {
                            try {
                                CameraStreamCodec.writeFrame(out, flags, bufferInfo.presentationTimeUs, bytes)
                                true
                            } catch (_: Exception) {
                                false
                            }
                        }
                    }
                    if (!written) {
                        break
                    }
                }
            } finally {
                try {
                    codec.releaseOutputBuffer(outIndex, false)
                } catch (_: Exception) {
                }
            }
        }

        if (running) {
            stop(notifyMac = false)
        }
    }

    private fun teardownEncoderAndCamera() {
        try {
            activeCamera?.cameraControl?.enableTorch(false)
        } catch (_: Exception) {
        }
        activeCamera = null
        try {
            cameraProvider?.unbindAll()
        } catch (_: Exception) {
        }
        try {
            mediaCodec?.stop()
        } catch (_: Exception) {
        }
        try {
            mediaCodec?.release()
        } catch (_: Exception) {
        }
        mediaCodec = null
        try {
            encoderSurface?.release()
        } catch (_: Exception) {
        }
        encoderSurface = null
    }

    private fun failAndStop(message: String) {
        sendControlEnvelope(
            SessionFrameCodec.buildEnvelope("camera.error") {
                put("errorCode", "camera_failed")
                put("errorMessage", message)
            }
        )
        stop(notifyMac = false)
        onStateChanged(AndroidCameraState.Error(message))
    }

    companion object {
        private const val TAG = "NexLinkCamera"
    }
}
