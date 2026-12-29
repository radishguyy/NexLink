package com.nexlink.app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.nexlink.camera.AndroidCameraState
import com.nexlink.security.PinnedMacPeer
import com.nexlink.transfer.AndroidTransferItem
import com.nexlink.transport.DiscoveryState
import com.nexlink.transport.NexLinkCompanionService
import com.nexlink.transport.NexLinkServiceState
import com.nexlink.transport.SessionServerState
import java.util.Locale

class MainActivity : ComponentActivity() {
    private lateinit var identity: DeviceIdentity

    private var networkSnapshot by mutableStateOf(
        LocalNetworkSnapshot(false, false, "Checking…", null)
    )
    private var hasCameraPermission by mutableStateOf(false)

    private val notificationPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) {
            NexLinkCompanionService.start(this)
        }

    private val cameraPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            hasCameraPermission = granted
        }

    private val pickFileLauncher =
        registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri != null) {
                NexLinkServiceState.sendFile(uri)
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        identity = DeviceIdentity.fromBuild(NexLinkServiceState.loadOrCreateEphemeralId(this))
        NexLinkServiceState.refreshPinnedPeers(this)
        networkSnapshot = NetworkDiagnostics.inspect(this)
        hasCameraPermission = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CAMERA
        ) == PackageManager.PERMISSION_GRANTED

        setContent {
            val discoveryState by NexLinkServiceState.discoveryState.collectAsState()
            val sessionState by NexLinkServiceState.sessionState.collectAsState()
            val pendingPairing by NexLinkServiceState.pendingPairing.collectAsState()
            val pinnedPeers by NexLinkServiceState.pinnedPeers.collectAsState()
            val transfers by NexLinkServiceState.transfers.collectAsState()
            val cameraState by NexLinkServiceState.cameraState.collectAsState()

            NexLinkTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    CompanionScreen(
                        identity = identity,
                        discoveryState = discoveryState,
                        sessionState = sessionState,
                        cameraState = cameraState,
                        hasCameraPermission = hasCameraPermission,
                        pinnedPeers = pinnedPeers,
                        transfers = transfers,
                        networkSnapshot = networkSnapshot,
                        onStartService = { startCompanionWithPermissionCheck() },
                        onStopService = { NexLinkCompanionService.stop(this) },
                        onRefreshDiagnostics = {
                            networkSnapshot = NetworkDiagnostics.inspect(this)
                            NexLinkServiceState.refreshPinnedPeers(this)
                            hasCameraPermission = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.CAMERA
                            ) == PackageManager.PERMISSION_GRANTED
                        },
                        onUnpairPeer = { peerId ->
                            NexLinkServiceState.unpairPeer(this, peerId)
                        },
                        onRequestCameraPermission = {
                            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
                        },
                        onStopCamera = {
                            NexLinkServiceState.stopCamera()
                        },
                        onPickFileToSend = {
                            pickFileLauncher.launch(arrayOf("*/*"))
                        },
                        onCancelTransfer = { transferId ->
                            NexLinkServiceState.cancelTransfer(transferId)
                        },
                        onClearTransfers = {
                            NexLinkServiceState.clearCompletedTransfers()
                        }
                    )

                    pendingPairing?.let { prompt ->
                        AlertDialog(
                            onDismissRequest = { NexLinkServiceState.resolvePairing(false) },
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
                                Button(onClick = { NexLinkServiceState.resolvePairing(true) }) {
                                    Text("Allow")
                                }
                            },
                            dismissButton = {
                                TextButton(onClick = { NexLinkServiceState.resolvePairing(false) }) {
                                    Text("Reject")
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    private fun startCompanionWithPermissionCheck() {
        networkSnapshot = NetworkDiagnostics.inspect(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                return
            }
        }
        NexLinkCompanionService.start(this)
    }
}

@Composable
private fun CompanionScreen(
    identity: DeviceIdentity,
    discoveryState: DiscoveryState,
    sessionState: SessionServerState,
    cameraState: AndroidCameraState,
    hasCameraPermission: Boolean,
    pinnedPeers: List<PinnedMacPeer>,
    transfers: List<AndroidTransferItem>,
    networkSnapshot: LocalNetworkSnapshot,
    onStartService: () -> Unit,
    onStopService: () -> Unit,
    onRefreshDiagnostics: () -> Unit,
    onUnpairPeer: (String) -> Unit,
    onRequestCameraPermission: () -> Unit,
    onStopCamera: () -> Unit,
    onPickFileToSend: () -> Unit,
    onCancelTransfer: (String) -> Unit,
    onClearTransfers: () -> Unit
) {
    val isRunning = discoveryState is DiscoveryState.Advertising ||
        discoveryState is DiscoveryState.Starting ||
        sessionState is SessionServerState.Listening ||
        sessionState is SessionServerState.Pairing ||
        sessionState is SessionServerState.Authenticated

    val isAuthenticated = sessionState is SessionServerState.Authenticated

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

        MonochromeSectionCard(title = "Discovery & TLS Service") {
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

        MonochromeSectionCard(title = "Camera Streaming (H.264 → Mac)") {
            KeyValueLine("Permission", if (hasCameraPermission) "Granted" else "Not granted")
            KeyValueLine("Stream", cameraState.label)
            Spacer(modifier = Modifier.height(6.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!hasCameraPermission) {
                    Button(onClick = onRequestCameraPermission) {
                        Text("Grant Camera Permission")
                    }
                } else if (cameraState.isActive) {
                    OutlinedButton(onClick = onStopCamera) {
                        Text("Stop Camera")
                    }
                } else {
                    Text(
                        text = "Start and control the camera from the Camera tab on your paired Mac.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }

        MonochromeSectionCard(title = "Encrypted File Transfer") {
            Text(
                text = "Incoming files from paired Macs save to Downloads/NexLink with SHA-256 verification.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(modifier = Modifier.height(6.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(
                    onClick = onPickFileToSend,
                    enabled = isAuthenticated
                ) {
                    Text("Send File to Mac")
                }
                if (transfers.any { !it.state.isActive }) {
                    OutlinedButton(onClick = onClearTransfers) {
                        Text("Clear")
                    }
                }
            }

            if (transfers.isNotEmpty()) {
                Spacer(modifier = Modifier.height(8.dp))
                transfers.forEachIndexed { index, item ->
                    if (index > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(vertical = 8.dp),
                            color = MaterialTheme.colorScheme.outline
                        )
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = item.fileName,
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.Medium
                                )
                                Text(
                                    text = "${item.direction.label} · ${formatBytes(item.sizeBytes)} · ${item.state.label}",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            if (item.state.isActive) {
                                TextButton(onClick = { onCancelTransfer(item.id) }) {
                                    Text("Cancel")
                                }
                            }
                        }
                        if (item.state.isActive) {
                            LinearProgressIndicator(
                                progress = { item.progress },
                                modifier = Modifier.fillMaxWidth()
                            )
                        } else if (item.savedLocation != null) {
                            Text(
                                text = item.savedLocation,
                                style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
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
            text = "Runs as a foreground dataSync service using local TLS 1.3 + AndroidKeyStore. No root or broad storage permissions requested.",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

private fun formatBytes(bytes: Long): String {
    return when {
        bytes < 1024L -> "$bytes B"
        bytes < 1024L * 1024L -> String.format(Locale.US, "%.1f KB", bytes / 1024.0)
        bytes < 1024L * 1024L * 1024L -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
        else -> String.format(Locale.US, "%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0))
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
