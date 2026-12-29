package com.nexlink.transport

import android.util.Log
import com.nexlink.app.DeviceIdentity
import com.nexlink.security.KeystoreIdentity
import com.nexlink.security.PairingCrypto
import com.nexlink.security.PinnedMacPeer
import org.json.JSONObject
import java.io.OutputStream
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

data class PendingPairingRequest(
    val clientId: String,
    val clientName: String,
    val clientFingerprint: String,
    val sasCode: String
)

sealed interface SessionServerState {
    data object Stopped : SessionServerState
    data class Listening(val port: Int, val fingerprintPrefix: String) : SessionServerState
    data class Pairing(val peerName: String, val sasCode: String) : SessionServerState
    data class Authenticated(val peerName: String, val peerId: String) : SessionServerState
    data class Error(val message: String) : SessionServerState

    val label: String
        get() = when (this) {
            Stopped -> "Stopped"
            is Listening -> "TLS Listening (:$port)"
            is Pairing -> "Awaiting Approval ($peerName)"
            is Authenticated -> "Authenticated ($peerName)"
            is Error -> "Error: $message"
        }
}

/**
 * TLS 1.3 server bound on a local ephemeral port and advertised via `_nexlink._tcp.`.
 * Authenticates connecting Macs via channel-bound ECDSA P-256 signatures, explicit SAS pairing,
 * and multiplexes keepalive pings with bidirectional file transfer frames.
 */
class TlsSessionServer(
    private val keystoreIdentity: KeystoreIdentity,
    private val onStateChanged: (SessionServerState) -> Unit,
    private val onPairingPrompt: (PendingPairingRequest?) -> Unit,
    private val onPinnedPeersChanged: (List<PinnedMacPeer>) -> Unit,
    private val onFileMessage: (JSONObject) -> Unit = {},
    private val onCameraMessage: (JSONObject) -> Unit = {},
    private val onSessionEnded: () -> Unit = {}
) {
    private val secureRandom = SecureRandom()
    private val outputLock = Any()
    private var executor: ExecutorService? = null
    private var serverSocket: SSLServerSocket? = null
    private var activeClientSocket: SSLSocket? = null
    private var activeOutput: OutputStream? = null

    @Volatile
    private var activeClientId: String? = null
    @Volatile
    private var authenticated: Boolean = false
    private var pendingDecision: CompletableFuture<Boolean>? = null

    @Volatile
    private var running = false

    fun start(identity: DeviceIdentity): Int? {
        if (running) return serverSocket?.localPort

        return try {
            val tlsIdentity = keystoreIdentity.ensureServerIdentity()
            val socket = tlsIdentity.sslContext.serverSocketFactory
                .createServerSocket(0) as SSLServerSocket
            val supported = socket.supportedProtocols.toSet()
            val preferred = listOf("TLSv1.3", "TLSv1.2").filter { it in supported }
            if (preferred.isNotEmpty()) {
                socket.enabledProtocols = preferred.toTypedArray()
            }

            serverSocket = socket
            running = true
            val boundPort = socket.localPort
            val fpPrefix = tlsIdentity.certificateFingerprint.take(16)
            onStateChanged(SessionServerState.Listening(boundPort, fpPrefix))

            val pool = Executors.newSingleThreadExecutor { runnable ->
                Thread(runnable, "nexlink-tls-server").apply { isDaemon = true }
            }
            executor = pool
            pool.execute {
                acceptLoop(socket, identity, tlsIdentity.certificateFingerprint, boundPort, fpPrefix)
            }
            boundPort
        } catch (ex: Exception) {
            onStateChanged(SessionServerState.Error("TLS server failed: ${ex.message}"))
            null
        }
    }

    fun isAuthenticated(): Boolean = authenticated && activeOutput != null

    /**
     * Thread-safe outbound framed JSON write used by both keepalive pongs and file transfer chunks.
     */
    fun sendAuthenticatedEnvelope(json: JSONObject): Boolean {
        synchronized(outputLock) {
            val out = activeOutput
            if (!authenticated || out == null) return false
            return try {
                SessionFrameCodec.writeJson(out, json)
                true
            } catch (ex: Exception) {
                Log.w(TAG, "Outbound write failed: ${ex.message}")
                false
            }
        }
    }

    fun resolvePairingDecision(approved: Boolean) {
        pendingDecision?.complete(approved)
        pendingDecision = null
        onPairingPrompt(null)
    }

    fun disconnectPeer(peerId: String) {
        if (activeClientId == peerId) {
            val socket = activeClientSocket
            Thread {
                try {
                    socket?.let {
                        synchronized(outputLock) {
                            sendErrorLocked(it.outputStream, "peer_unpaired", "Unpaired on Android device.")
                        }
                        it.close()
                    }
                } catch (_: Exception) {
                }
            }.start()
            authenticated = false
            activeOutput = null
            activeClientSocket = null
            activeClientId = null
        }
    }

    fun stop() {
        running = false
        authenticated = false
        resolvePairingDecision(false)
        val socket = activeClientSocket
        activeClientSocket = null
        activeOutput = null
        activeClientId = null
        try {
            socket?.let {
                synchronized(outputLock) {
                    sendErrorLocked(it.outputStream, "service_stopped", "Service stopped on Android device.")
                }
                it.close()
            }
        } catch (_: Exception) {
        }
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
        serverSocket = null
        executor?.shutdownNow()
        executor = null
        onSessionEnded()
        onStateChanged(SessionServerState.Stopped)
    }

    private fun acceptLoop(
        server: SSLServerSocket,
        identity: DeviceIdentity,
        serverCertFP: String,
        boundPort: Int,
        fpPrefix: String
    ) {
        while (running && !server.isClosed) {
            val client = try {
                server.accept() as SSLSocket
            } catch (_: Exception) {
                break
            }

            activeClientSocket = client
            try {
                handleClient(client, identity, serverCertFP)
            } catch (ex: Exception) {
                Log.w(TAG, "TLS client session ended: ${ex.javaClass.simpleName}: ${ex.message}")
            } finally {
                authenticated = false
                synchronized(outputLock) {
                    activeOutput = null
                }
                onPairingPrompt(null)
                pendingDecision = null
                try {
                    client.close()
                } catch (_: Exception) {
                }
                activeClientSocket = null
                activeClientId = null
                onSessionEnded()
                if (running) {
                    onStateChanged(SessionServerState.Listening(boundPort, fpPrefix))
                }
            }
        }
    }

    private fun handleClient(client: SSLSocket, identity: DeviceIdentity, serverCertFP: String) {
        client.soTimeout = 15_000
        client.startHandshake()

        val input = client.inputStream
        val output = client.outputStream

        // 1. Send fresh 32-byte challenge bound to this server's TLS certificate fingerprint.
        val nonceBytes = ByteArray(32).also { secureRandom.nextBytes(it) }
        val nonceBase64 = Base64.getEncoder().encodeToString(nonceBytes)

        val challenge = SessionFrameCodec.buildEnvelope("auth.challenge") {
            put("deviceId", identity.id)
            put("deviceName", identity.displayName)
            put("fingerprint", serverCertFP)
            put("nonceBase64", nonceBase64)
        }
        synchronized(outputLock) { SessionFrameCodec.writeJson(output, challenge) }

        // 2. Read and cryptographically verify client's auth.response.
        val response = SessionFrameCodec.readJson(input) ?: return
        if (response.optString("type") != "auth.response") {
            synchronized(outputLock) { sendErrorLocked(output, "unexpected_message", "Expected auth.response") }
            return
        }

        val clientId = response.optString("deviceId").trim()
        val clientName = response.optString("deviceName", "Mac").trim().ifEmpty { "Mac" }
        val clientFP = response.optString("fingerprint").trim().lowercase()
        val clientPubDer = response.optString("publicKeyDerBase64").trim()
        val signatureDer = response.optString("signatureDerBase64").trim()
        val pairingRequested = response.optBoolean("pairingRequested", false)

        val signatureValid = clientId.isNotEmpty() && PairingCrypto.verifyClientSignature(
            publicKeyDerBase64 = clientPubDer,
            expectedFingerprint = clientFP,
            serverCertFingerprint = serverCertFP,
            nonceBase64 = nonceBase64,
            signatureDerBase64 = signatureDer
        )

        if (!signatureValid) {
            synchronized(outputLock) { sendErrorLocked(output, "invalid_signature", "Client ECDSA signature verification failed.") }
            return
        }

        val alreadyPinned = keystoreIdentity.isPinned(clientId, clientFP)

        if (!alreadyPinned) {
            if (!pairingRequested) {
                synchronized(outputLock) {
                    SessionFrameCodec.writeJson(
                        output,
                        SessionFrameCodec.buildEnvelope("pair.reject") {
                            put("errorMessage", "Mac is not paired yet.")
                        }
                    )
                }
                return
            }

            val sasCode = PairingCrypto.computeSasCode(clientFP, serverCertFP)
            val decisionFuture = CompletableFuture<Boolean>()
            pendingDecision = decisionFuture
            onStateChanged(SessionServerState.Pairing(clientName, sasCode))
            onPairingPrompt(
                PendingPairingRequest(
                    clientId = clientId,
                    clientName = clientName,
                    clientFingerprint = clientFP,
                    sasCode = sasCode
                )
            )

            val approved = try {
                decisionFuture.get(60, TimeUnit.SECONDS)
            } catch (_: Exception) {
                false
            } finally {
                pendingDecision = null
                onPairingPrompt(null)
            }

            if (!approved) {
                synchronized(outputLock) {
                    SessionFrameCodec.writeJson(
                        output,
                        SessionFrameCodec.buildEnvelope("pair.reject") {
                            put("errorMessage", "Pairing rejected or timed out on Android.")
                        }
                    )
                }
                return
            }

            keystoreIdentity.pinPeer(
                PinnedMacPeer(
                    deviceId = clientId,
                    deviceName = clientName,
                    fingerprint = clientFP,
                    publicKeyDerBase64 = clientPubDer,
                    pairedAtMs = System.currentTimeMillis()
                )
            )
            onPinnedPeersChanged(keystoreIdentity.loadPinnedPeers())

            synchronized(outputLock) {
                SessionFrameCodec.writeJson(
                    output,
                    SessionFrameCodec.buildEnvelope("pair.confirm") {
                        put("deviceId", identity.id)
                        put("deviceName", identity.displayName)
                    }
                )
            }

            val hello = SessionFrameCodec.readJson(input) ?: return
            if (hello.optString("type") != "session.hello") {
                synchronized(outputLock) { sendErrorLocked(output, "unexpected_message", "Expected session.hello") }
                return
            }
        }

        // 3. Confirm authenticated session and enter multiplexed frame loop.
        synchronized(outputLock) {
            activeOutput = output
            authenticated = true
            SessionFrameCodec.writeJson(
                output,
                SessionFrameCodec.buildEnvelope("session.ack") {
                    put("deviceId", identity.id)
                    put("deviceName", identity.displayName)
                    put("authenticated", true)
                    put("capabilities", SessionFrameCodec.jsonArrayOf("ping", "files", "camera"))
                }
            )
        }

        activeClientId = clientId
        onStateChanged(SessionServerState.Authenticated(clientName, clientId))
        client.soTimeout = 30_000

        while (running && !client.isClosed) {
            val msg = SessionFrameCodec.readJson(input) ?: break
            val type = msg.optString("type")
            when {
                type == "session.ping" -> {
                    val ts = msg.optLong("timestampMs", System.currentTimeMillis())
                    sendAuthenticatedEnvelope(
                        SessionFrameCodec.buildEnvelope("session.pong") {
                            put("timestampMs", ts)
                        }
                    )
                }
                type == "session.error" -> {
                    if (msg.optString("errorCode") == "peer_unpaired") {
                        keystoreIdentity.unpair(clientId)
                        onPinnedPeersChanged(keystoreIdentity.loadPinnedPeers())
                        break
                    }
                }
                type.startsWith("file.") -> {
                    onFileMessage(msg)
                }
                type.startsWith("camera.") -> {
                    onCameraMessage(msg)
                }
                else -> {
                    synchronized(outputLock) {
                        sendErrorLocked(output, "unsupported_type", "Unsupported frame type '$type'")
                    }
                }
            }
        }
    }

    private fun sendErrorLocked(output: OutputStream, code: String, message: String) {
        try {
            SessionFrameCodec.writeJson(
                output,
                SessionFrameCodec.buildEnvelope("session.error") {
                    put("errorCode", code)
                    put("errorMessage", message)
                }
            )
        } catch (_: Exception) {
        }
    }

    companion object {
        private const val TAG = "NexLinkTLS"
    }
}
