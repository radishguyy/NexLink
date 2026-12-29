package com.nexlink.app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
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
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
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
                        PairingApprovalDialog(
                            clientName = prompt.clientName,
                            sasCode = prompt.sasCode,
                            onApprove = { NexLinkServiceState.resolvePairing(true) },
                            onReject = { NexLinkServiceState.resolvePairing(false) }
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
    val isLive = isAuthenticated || cameraState.isActive || sessionState is SessionServerState.Pairing

    val statusText = when {
        cameraState.isActive && sessionState is SessionServerState.Authenticated ->
            "Camera live · ${sessionState.peerName}"
        cameraState.isActive -> "Camera live"
        sessionState is SessionServerState.Authenticated ->
            "Connected to ${sessionState.peerName}"
        sessionState is SessionServerState.Pairing ->
            "Pairing with ${sessionState.peerName}…"
        sessionState is SessionServerState.Error ->
            sessionState.message
        isRunning -> "Ready for Mac"
        else -> "Off"
    }

    var detailsExpanded by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .safeDrawingPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        // Minimal Notion-style header
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = "NexLink",
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = (-0.5).sp,
                color = MaterialTheme.colorScheme.onBackground
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LivePulseDot(
                    filled = isRunning,
                    pulsing = isLive
                )
                Text(
                    text = statusText,
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (isRunning) {
                        MaterialTheme.colorScheme.onBackground
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }

        // Primary action surface
        NotionCard {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (isRunning) {
                    NotionSecondaryButton(
                        text = "Stop",
                        onClick = onStopService,
                        modifier = Modifier.fillMaxWidth()
                    )
                } else {
                    NotionPrimaryButton(
                        text = "Start",
                        onClick = onStartService,
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                AnimatedVisibility(
                    visible = isRunning,
                    enter = fadeIn(tween(180)) + expandVertically(tween(200)),
                    exit = fadeOut(tween(140)) + shrinkVertically(tween(180))
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            NotionPrimaryButton(
                                text = "Send File",
                                onClick = onPickFileToSend,
                                enabled = isAuthenticated,
                                modifier = Modifier.weight(1f)
                            )

                            when {
                                !hasCameraPermission -> {
                                    NotionSecondaryButton(
                                        text = "Allow Camera",
                                        onClick = onRequestCameraPermission,
                                        modifier = Modifier.weight(1f)
                                    )
                                }
                                cameraState.isActive -> {
                                    NotionPrimaryButton(
                                        text = "Stop Camera",
                                        onClick = onStopCamera,
                                        modifier = Modifier.weight(1f)
                                    )
                                }
                                else -> {
                                    NotionSecondaryButton(
                                        text = "Camera Ready",
                                        onClick = {},
                                        enabled = false,
                                        modifier = Modifier.weight(1f)
                                    )
                                }
                            }
                        }

                        val helperText = when {
                            !networkSnapshot.isLocalTransport ->
                                "Connect to the same Wi-Fi network as your Mac."
                            !isAuthenticated ->
                                "Open NexLink on your Mac to connect."
                            !hasCameraPermission ->
                                "Grant camera access to use this phone as a Mac webcam."
                            else -> null
                        }
                        if (helperText != null) {
                            Text(
                                text = helperText,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }

        // Transfers card — appears only when active or recent transfers exist
        AnimatedVisibility(
            visible = transfers.isNotEmpty(),
            enter = fadeIn(tween(180)) + expandVertically(tween(200)),
            exit = fadeOut(tween(140)) + shrinkVertically(tween(180))
        ) {
            NotionCard {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "Transfers",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.Medium,
                            color = MaterialTheme.colorScheme.onBackground
                        )
                        if (transfers.any { !it.state.isActive }) {
                            TextButton(
                                onClick = onClearTransfers,
                                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)
                            ) {
                                Text(
                                    text = "Clear",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }

                    transfers.forEachIndexed { index, item ->
                        if (index > 0) {
                            HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp)
                                ) {
                                    Text(
                                        text = item.fileName,
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        color = MaterialTheme.colorScheme.onBackground
                                    )
                                    Text(
                                        text = "${item.direction.label} · ${formatBytes(item.sizeBytes)} · ${item.state.label}",
                                        style = MaterialTheme.typography.labelSmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                                if (item.state.isActive) {
                                    TextButton(
                                        onClick = { onCancelTransfer(item.id) },
                                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)
                                    ) {
                                        Text(
                                            text = "Cancel",
                                            style = MaterialTheme.typography.labelMedium,
                                            color = MaterialTheme.colorScheme.onBackground
                                        )
                                    }
                                }
                            }
                            if (item.state.isActive) {
                                LinearProgressIndicator(
                                    progress = { item.progress },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(3.dp),
                                    color = MaterialTheme.colorScheme.primary,
                                    trackColor = MaterialTheme.colorScheme.outline
                                )
                            } else if (item.savedLocation != null) {
                                Text(
                                    text = item.savedLocation,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }
        }

        // Single collapsible Details disclosure for Paired Macs & technical info
        val chevronRotation by animateFloatAsState(
            targetValue = if (detailsExpanded) 90f else 0f,
            animationSpec = tween(durationMillis = 180, easing = EaseInOut),
            label = "detailsChevron"
        )
        val detailsSummary = buildString {
            if (pinnedPeers.isNotEmpty()) {
                append("${pinnedPeers.size} paired")
            } else {
                append("Not paired")
            }
            networkSnapshot.localIPv4?.let {
                append(" · ")
                append(networkSnapshot.transportLabel)
            }
        }

        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .animateContentSize(animationSpec = tween(durationMillis = 200, easing = EaseInOut)),
            shape = RoundedCornerShape(10.dp),
            color = MaterialTheme.colorScheme.surface,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
        ) {
            Column {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { detailsExpanded = !detailsExpanded }
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        ChevronIcon(
                            modifier = Modifier
                                .size(12.dp)
                                .rotate(chevronRotation)
                        )
                        Text(
                            text = "Details",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            color = MaterialTheme.colorScheme.onBackground
                        )
                    }
                    Text(
                        text = detailsSummary,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }

                if (detailsExpanded) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        // Paired Macs
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                text = "Paired Macs",
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.Medium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            if (pinnedPeers.isEmpty()) {
                                Text(
                                    text = "No paired Macs yet.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            } else {
                                pinnedPeers.forEachIndexed { index, peer ->
                                    if (index > 0) {
                                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                                    }
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text(
                                            text = peer.deviceName,
                                            style = MaterialTheme.typography.bodySmall,
                                            fontWeight = FontWeight.Medium,
                                            color = MaterialTheme.colorScheme.onBackground,
                                            modifier = Modifier.weight(1f),
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        TextButton(
                                            onClick = { onUnpairPeer(peer.deviceId) },
                                            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)
                                        ) {
                                            Text(
                                                text = "Unpair",
                                                style = MaterialTheme.typography.labelMedium,
                                                color = MaterialTheme.colorScheme.onBackground
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        HorizontalDivider(color = MaterialTheme.colorScheme.outline)

                        // Device & network specs
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            KeyValueLine("Device", identity.displayName)
                            KeyValueLine("Android", "${identity.osVersion} (API ${identity.sdkInt})")
                            KeyValueLine(
                                "Local IP",
                                networkSnapshot.localIPv4 ?: "Unavailable",
                                mono = true
                            )
                            KeyValueLine("Service", DeviceIdentity.SERVICE_TYPE, mono = true)
                            KeyValueLine("Camera", cameraState.label)
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End
                        ) {
                            TextButton(
                                onClick = onRefreshDiagnostics,
                                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    text = "Refresh",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onBackground
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PairingApprovalDialog(
    clientName: String,
    sasCode: String,
    onApprove: () -> Unit,
    onReject: () -> Unit
) {
    val formattedCode = if (sasCode.length == 6) {
        "${sasCode.substring(0, 3)} ${sasCode.substring(3, 6)}"
    } else {
        sasCode
    }

    AlertDialog(
        onDismissRequest = onReject,
        containerColor = MaterialTheme.colorScheme.background,
        titleContentColor = MaterialTheme.colorScheme.onBackground,
        textContentColor = MaterialTheme.colorScheme.onBackground,
        shape = RoundedCornerShape(14.dp),
        title = {
            Text(
                text = "Pair with $clientName?",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold
            )
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(
                    text = "Confirm this code matches your Mac before allowing access.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(10.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 16.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            text = formattedCode,
                            style = MaterialTheme.typography.headlineMedium.copy(
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.SemiBold,
                                letterSpacing = 4.sp
                            ),
                            color = MaterialTheme.colorScheme.onBackground
                        )
                    }
                }
            }
        },
        confirmButton = {
            Button(
                onClick = onApprove,
                shape = RoundedCornerShape(8.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary
                )
            ) {
                Text("Allow", fontWeight = FontWeight.Medium)
            }
        },
        dismissButton = {
            TextButton(onClick = onReject) {
                Text(
                    text = "Reject",
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    )
}

@Composable
private fun NotionCard(
    content: @Composable () -> Unit
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(10.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
    ) {
        Box(modifier = Modifier.padding(16.dp)) {
            content()
        }
    }
}

@Composable
private fun NotionPrimaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true
) {
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed && enabled) 0.97f else 1f,
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
        label = "primaryBtnScale"
    )

    Button(
        onClick = onClick,
        enabled = enabled,
        interactionSource = interactionSource,
        modifier = modifier
            .height(44.dp)
            .scale(scale),
        shape = RoundedCornerShape(8.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = MaterialTheme.colorScheme.primary,
            contentColor = MaterialTheme.colorScheme.onPrimary,
            disabledContainerColor = MaterialTheme.colorScheme.surfaceVariant,
            disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant
        ),
        elevation = ButtonDefaults.buttonElevation(
            defaultElevation = 0.dp,
            pressedElevation = 0.dp,
            disabledElevation = 0.dp
        )
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun NotionSecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true
) {
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed && enabled) 0.97f else 1f,
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
        label = "secondaryBtnScale"
    )

    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = interactionSource,
        modifier = modifier
            .height(44.dp)
            .scale(scale),
        shape = RoundedCornerShape(8.dp),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = MaterialTheme.colorScheme.background,
            contentColor = MaterialTheme.colorScheme.onBackground,
            disabledContainerColor = MaterialTheme.colorScheme.surface,
            disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant
        )
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun LivePulseDot(
    filled: Boolean,
    pulsing: Boolean
) {
    val ink = MaterialTheme.colorScheme.onBackground
    val muted = MaterialTheme.colorScheme.onSurfaceVariant

    val pulseProgress = if (pulsing) {
        val transition = rememberInfiniteTransition(label = "livePulse")
        val value by transition.animateFloat(
            initialValue = 0f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 1600, easing = EaseInOut),
                repeatMode = RepeatMode.Restart
            ),
            label = "pulseProgress"
        )
        value
    } else {
        0f
    }

    Canvas(modifier = Modifier.size(16.dp)) {
        val center = Offset(size.width / 2f, size.height / 2f)
        val dotRadius = 3.5.dp.toPx()

        if (pulsing) {
            val ringRadius = dotRadius + (size.minDimension / 2f - dotRadius) * pulseProgress
            val ringAlpha = (1f - pulseProgress) * 0.35f
            drawCircle(
                color = ink.copy(alpha = ringAlpha),
                radius = ringRadius,
                center = center,
                style = Stroke(width = 1.2.dp.toPx())
            )
        }

        if (filled) {
            drawCircle(
                color = ink,
                radius = dotRadius,
                center = center
            )
        } else {
            drawCircle(
                color = muted,
                radius = dotRadius,
                center = center,
                style = Stroke(width = 1.3.dp.toPx())
            )
        }
    }
}

@Composable
private fun ChevronIcon(modifier: Modifier = Modifier) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Canvas(modifier = modifier) {
        val stroke = 1.6.dp.toPx()
        val left = size.width * 0.32f
        val right = size.width * 0.72f
        val top = size.height * 0.2f
        val midY = size.height * 0.5f
        val bottom = size.height * 0.8f
        drawLine(color, Offset(left, top), Offset(right, midY), strokeWidth = stroke, cap = StrokeCap.Round)
        drawLine(color, Offset(right, midY), Offset(left, bottom), strokeWidth = stroke, cap = StrokeCap.Round)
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
private fun KeyValueLine(label: String, value: String, mono: Boolean = false) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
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
