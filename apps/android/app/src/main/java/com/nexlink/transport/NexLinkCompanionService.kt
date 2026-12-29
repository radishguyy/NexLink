package com.nexlink.transport

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import com.nexlink.app.DeviceIdentity
import com.nexlink.app.MainActivity
import com.nexlink.security.KeystoreIdentity
import com.nexlink.security.PinnedMacPeer
import com.nexlink.transfer.AndroidTransferItem
import com.nexlink.transfer.FileTransferEngine
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.UUID

/**
 * Process-scoped state holder bridging `NexLinkCompanionService` and `MainActivity` safely across
 * orientation changes, app switching, and background execution.
 */
object NexLinkServiceState {
    private val _discoveryState = MutableStateFlow<DiscoveryState>(DiscoveryState.Stopped)
    val discoveryState: StateFlow<DiscoveryState> = _discoveryState.asStateFlow()

    private val _sessionState = MutableStateFlow<SessionServerState>(SessionServerState.Stopped)
    val sessionState: StateFlow<SessionServerState> = _sessionState.asStateFlow()

    private val _pendingPairing = MutableStateFlow<PendingPairingRequest?>(null)
    val pendingPairing: StateFlow<PendingPairingRequest?> = _pendingPairing.asStateFlow()

    private val _pinnedPeers = MutableStateFlow<List<PinnedMacPeer>>(emptyList())
    val pinnedPeers: StateFlow<List<PinnedMacPeer>> = _pinnedPeers.asStateFlow()

    private val _transfers = MutableStateFlow<List<AndroidTransferItem>>(emptyList())
    val transfers: StateFlow<List<AndroidTransferItem>> = _transfers.asStateFlow()

    @Volatile
    internal var activeService: NexLinkCompanionService? = null

    internal fun updateDiscovery(state: DiscoveryState) {
        _discoveryState.value = state
    }

    internal fun updateSession(state: SessionServerState) {
        _sessionState.value = state
    }

    internal fun updatePendingPairing(request: PendingPairingRequest?) {
        _pendingPairing.value = request
    }

    internal fun updatePinnedPeers(peers: List<PinnedMacPeer>) {
        _pinnedPeers.value = peers
    }

    internal fun updateTransfers(items: List<AndroidTransferItem>) {
        _transfers.value = items
    }

    fun refreshPinnedPeers(context: Context) {
        _pinnedPeers.value = KeystoreIdentity(context).loadPinnedPeers()
    }

    fun resolvePairing(approved: Boolean) {
        activeService?.resolvePairing(approved)
    }

    fun unpairPeer(context: Context, peerId: String) {
        val keystore = KeystoreIdentity(context)
        keystore.unpair(peerId)
        activeService?.disconnectPeer(peerId)
        _pinnedPeers.value = keystore.loadPinnedPeers()
    }

    fun sendFile(uri: Uri) {
        activeService?.sendFile(uri)
    }

    fun cancelTransfer(transferId: String) {
        activeService?.cancelTransfer(transferId)
    }

    fun clearCompletedTransfers() {
        activeService?.clearCompletedTransfers()
    }

    fun loadOrCreateEphemeralId(context: Context): String {
        val prefs = context.applicationContext.getSharedPreferences("nexlink_identity", Context.MODE_PRIVATE)
        val existing = prefs.getString("ephemeral_id", null)
        if (!existing.isNullOrBlank()) return existing
        val generated = UUID.randomUUID().toString()
        prefs.edit().putString("ephemeral_id", generated).apply()
        return generated
    }
}

/**
 * Persistent Foreground Service (`dataSync`) keeping TLS 1.3 pairing, mDNS discovery, and encrypted
 * file transfers alive when switching apps or locking the screen.
 */
class NexLinkCompanionService : Service() {
    private lateinit var identity: DeviceIdentity
    private lateinit var keystoreIdentity: KeystoreIdentity
    private lateinit var tlsServer: TlsSessionServer
    private lateinit var advertiser: DiscoveryAdvertiser
    private lateinit var transferEngine: FileTransferEngine

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()

        identity = DeviceIdentity.fromBuild(NexLinkServiceState.loadOrCreateEphemeralId(this))
        keystoreIdentity = KeystoreIdentity(this)
        NexLinkServiceState.updatePinnedPeers(keystoreIdentity.loadPinnedPeers())

        transferEngine = FileTransferEngine(
            context = this,
            sendEnvelope = { json -> tlsServer.sendAuthenticatedEnvelope(json) },
            onTransfersChanged = { list -> NexLinkServiceState.updateTransfers(list) }
        )

        tlsServer = TlsSessionServer(
            keystoreIdentity = keystoreIdentity,
            onStateChanged = { state ->
                NexLinkServiceState.updateSession(state)
                updateNotification(state.label)
            },
            onPairingPrompt = { prompt ->
                NexLinkServiceState.updatePendingPairing(prompt)
            },
            onPinnedPeersChanged = { peers ->
                NexLinkServiceState.updatePinnedPeers(peers)
            },
            onFileMessage = { msg ->
                transferEngine.handleMessage(msg)
            },
            onSessionEnded = {
                transferEngine.onSessionClosed()
            }
        )

        advertiser = DiscoveryAdvertiser(this) { state ->
            NexLinkServiceState.updateDiscovery(state)
        }

        NexLinkServiceState.activeService = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopCompanion()
            stopSelf()
            return START_NOT_STICKY
        }

        startForegroundCompat(buildNotification("Starting TLS companion…"))
        val tlsPort = tlsServer.start(identity)
        if (tlsPort != null) {
            advertiser.start(identity, tlsPort)
            updateNotification("Listening on :$tlsPort (_nexlink._tcp.)")
        } else {
            stopSelf()
            return START_NOT_STICKY
        }

        return START_STICKY
    }

    override fun onDestroy() {
        stopCompanion()
        if (NexLinkServiceState.activeService === this) {
            NexLinkServiceState.activeService = null
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    fun resolvePairing(approved: Boolean) {
        tlsServer.resolvePairingDecision(approved)
    }

    fun disconnectPeer(peerId: String) {
        tlsServer.disconnectPeer(peerId)
    }

    fun sendFile(uri: Uri) {
        transferEngine.sendUri(uri)
    }

    fun cancelTransfer(transferId: String) {
        transferEngine.cancel(transferId)
    }

    fun clearCompletedTransfers() {
        transferEngine.clearCompleted()
    }

    private fun stopCompanion() {
        advertiser.stop()
        tlsServer.stop()
        transferEngine.shutdown()
        NexLinkServiceState.updateDiscovery(DiscoveryState.Stopped)
        NexLinkServiceState.updateSession(SessionServerState.Stopped)
        NexLinkServiceState.updatePendingPairing(null)
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(statusText: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        manager.notify(NOTIFICATION_ID, buildNotification(statusText))
    }

    private fun buildNotification(statusText: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, NexLinkCompanionService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("NexLink Active")
            .setContentText(statusText)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(openPending)
            .addAction(0, "Stop", stopPending)
            .build()
    }

    private fun ensureNotificationChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "NexLink Companion Service",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps local TLS 1.3 discovery and file transfers active in the background."
        }
        manager.createNotificationChannel(channel)
    }

    companion object {
        private const val CHANNEL_ID = "nexlink_companion"
        private const val NOTIFICATION_ID = 3001
        const val ACTION_START = "com.nexlink.action.START"
        const val ACTION_STOP = "com.nexlink.action.STOP"

        fun start(context: Context) {
            val intent = Intent(context, NexLinkCompanionService::class.java).apply {
                action = ACTION_START
            }
            context.startForegroundService(intent)
        }

        fun stop(context: Context) {
            val intent = Intent(context, NexLinkCompanionService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }
    }
}
