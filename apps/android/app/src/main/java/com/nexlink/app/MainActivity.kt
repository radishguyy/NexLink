package com.nexlink.app

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.nexlink.security.KeystoreIdentity
import com.nexlink.security.PinnedMacPeer
import com.nexlink.transport.DiscoveryAdvertiser
import com.nexlink.transport.DiscoveryState
import com.nexlink.transport.PendingPairingRequest
import com.nexlink.transport.SessionServerState
import com.nexlink.transport.TlsSessionServer
import java.util.UUID

class MainActivity : ComponentActivity() {
    private lateinit var identity: DeviceIdentity
    private lateinit var keystoreIdentity: KeystoreIdentity
    private lateinit var tlsServer: TlsSessionServer
    private lateinit var advertiser: DiscoveryAdvertiser

    private var discoveryState by mutableStateOf<DiscoveryState>(DiscoveryState.Stopped)
    private var sessionState by mutableStateOf<SessionServerState>(SessionServerState.Stopped)
    private var pendingPairing by mutableStateOf<PendingPairingRequest?>(null)
    private var pinnedPeers by mutableStateOf<List<PinnedMacPeer>>(emptyList())
    private var networkSnapshot by mutableStateOf(
        LocalNetworkSnapshot(false, false, "Checking…", null)
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        identity = DeviceIdentity.fromBuild(loadOrCreateEphemeralId())
        keystoreIdentity = KeystoreIdentity(this)
        pinnedPeers = keystoreIdentity.loadPinnedPeers()
        networkSnapshot = NetworkDiagnostics.inspect(this)

        tlsServer = TlsSessionServer(
            keystoreIdentity = keystoreIdentity,
            onStateChanged = { state -> runOnUiThread { sessionState = state } },
            onPairingPrompt = { prompt -> runOnUiThread { pendingPairing = prompt } },
            onPinnedPeersChanged = { peers -> runOnUiThread { pinnedPeers = peers } }
        )

        advertiser = DiscoveryAdvertiser(this) { state ->
            runOnUiThread { discoveryState = state }
        }

        setContent {
            NexLinkTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    CompanionScreen(
                        identity = identity,
                        discoveryState = discoveryState,
                        sessionState = sessionState,
                        pinnedPeers = pinnedPeers,
                        networkSnapshot = networkSnapshot,
                        onStartService = {
                            networkSnapshot = NetworkDiagnostics.inspect(this)
                            val tlsPort = tlsServer.start(identity)
                            if (tlsPort != null) {
                                advertiser.start(identity, tlsPort)
                            }
                        },
                        onStopService = {
                            advertiser.stop()
                            tlsServer.stop()
                        },
                        onRefreshDiagnostics = {
                            networkSnapshot = NetworkDiagnostics.inspect(this)
                            pinnedPeers = keystoreIdentity.loadPinnedPeers()
                        },
                        onUnpairPeer = { peerId ->
                            keystoreIdentity.unpair(peerId)
                            tlsServer.disconnectPeer(peerId)
                            pinnedPeers = keystoreIdentity.loadPinnedPeers()
                        }
                    )

                    pendingPairing?.let { prompt ->
                        AlertDialog(
                            onDismissRequest = { tlsServer.resolvePairingDecision(false) },
                            title = {
                                Text(
                                    text = "Pair with ${prompt.clientName}?",
                                    fontWeight = FontWeight.SemiBold
                                )
                            },
                            text = {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(
                                        text = "Verify this 6-digit code matches the code shown on your Mac before allowing access:",
                                        style = MaterialTheme.typography.bodySmall
                                    )
                                    Text(
                                        text = prompt.sasCode,
                                        style = MaterialTheme.typography.headlineMedium.copy(
                                            fontFamily = FontFamily.Monospace,
                                            fontWeight = FontWeight.SemiBold
                                        )
                                    )
                                    Text(
                                        text = "Key: ${prompt.clientFingerprint.take(20)}…",
                                        style = MaterialTheme.typography.labelSmall.copy(
                                            fontFamily = FontFamily.Monospace
                                        ),
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            },
                            confirmButton = {
                                Button(onClick = { tlsServer.resolvePairingDecision(true) }) {
                                    Text("Allow")
                                }
                            },
                            dismissButton = {
                                TextButton(onClick = { tlsServer.resolvePairingDecision(false) }) {
                                    Text("Reject")
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        if (!isChangingConfigurations) {
            advertiser.stop()
            tlsServer.stop()
        }
        super.onDestroy()
    }

    private fun loadOrCreateEphemeralId(): String {
        val prefs = getSharedPreferences("nexlink_identity", Context.MODE_PRIVATE)
        val existing = prefs.getString("ephemeral_id", null)
        if (!existing.isNullOrBlank()) return existing
        val generated = UUID.randomUUID().toString()
        prefs.edit().putString("ephemeral_id", generated).apply()
        return generated
    }
}

@Composable
private fun CompanionScreen(
    identity: DeviceIdentity,
    discoveryState: DiscoveryState,
    sessionState: SessionServerState,
    pinnedPeers: List<PinnedMacPeer>,
    networkSnapshot: LocalNetworkSnapshot,
    onStartService: () -> Unit,
    onStopService: () -> Unit,
    onRefreshDiagnostics: () -> Unit,
    onUnpairPeer: (String) -> Unit
) {
    val isRunning = discoveryState is DiscoveryState.Advertising ||
        discoveryState is DiscoveryState.Starting ||
        sessionState is SessionServerState.Listening ||
        sessionState is SessionServerState.Pairing ||
        sessionState is SessionServerState.Authenticated

    Column(
        modifier = Modifier
            .fillMaxSize()
            .safeDrawingPadding()
            .verticalScroll(rememberScrollState())
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = "NexLink",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.SemiBold
            )
            Text(
                text = "Your Android. Your Mac. One connected workspace.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        MonochromeSectionCard(title = "Discovery & TLS Session") {
            KeyValueLine("Service Type", DeviceIdentity.SERVICE_TYPE, mono = true)
            KeyValueLine("Discovery", discoveryState.label)
            KeyValueLine("TLS Session", sessionState.label)
            Spacer(modifier = Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (isRunning) {
                    OutlinedButton(onClick = onStopService) {
                        Text("Stop Service")
                    }
                } else {
                    Button(onClick = onStartService) {
                        Text("Start Service")
                    }
                }
                OutlinedButton(onClick = onRefreshDiagnostics) {
                    Text("Refresh")
                }
            }
        }

        MonochromeSectionCard(title = "Paired Macs (${pinnedPeers.size})") {
            if (pinnedPeers.isEmpty()) {
                Text(
                    text = "No paired Macs yet. Start the service and click Pair TLS on your Mac.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            } else {
                pinnedPeers.forEachIndexed { index, peer ->
                    if (index > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(vertical = 6.dp),
                            color = MaterialTheme.colorScheme.outline
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = peer.deviceName,
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.Medium
                            )
                            Text(
                                text = "SHA-256: ${peer.fingerprint.take(20)}…",
                                style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        TextButton(onClick = { onUnpairPeer(peer.deviceId) }) {
                            Text("Unpair")
                        }
                    }
                }
            }
        }

        MonochromeSectionCard(title = "Device Identity") {
            KeyValueLine("Name", identity.displayName)
            KeyValueLine("Manufacturer", identity.manufacturer)
            KeyValueLine("Model", identity.model)
            KeyValueLine("Android", "${identity.osVersion} (API ${identity.sdkInt})")
            KeyValueLine("Ephemeral ID", identity.id.take(12) + "…", mono = true)
        }

        MonochromeSectionCard(title = "Local Connection Diagnostics") {
            KeyValueLine("Network", if (networkSnapshot.isConnected) "Connected" else "Disconnected")
            KeyValueLine("Transport", networkSnapshot.transportLabel)
            KeyValueLine("Local IPv4", networkSnapshot.localIPv4 ?: "Unavailable", mono = true)
            KeyValueLine("Protocol", "TLS 1.3 · v${DeviceIdentity.PROTOCOL_VERSION}", mono = true)
            if (!networkSnapshot.isLocalTransport) {
                HorizontalDivider(
                    modifier = Modifier.padding(vertical = 8.dp),
                    color = MaterialTheme.colorScheme.outline
                )
                Text(
                    text = "Connect to the same local Wi-Fi network as your Mac for Bonjour discovery.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }

        Text(
            text = "Local-only TLS 1.3 pairing backed by AndroidKeyStore. No root access, camera, notification, or file permissions are requested.",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun MonochromeSectionCard(
    title: String,
    content: @Composable () -> Unit
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(8.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Text(
                text = title.uppercase(),
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            content()
        }
    }
}

@Composable
private fun KeyValueLine(label: String, value: String, mono: Boolean = false) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Text(
            text = value,
            style = MaterialTheme.typography.bodySmall.copy(
                fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default
            ),
            color = MaterialTheme.colorScheme.onSurface
        )
    }
}
