import SwiftUI
import NexLinkCore

public struct OverviewView: View {
    @Bindable public var manager: ConnectionManager
    public let onAddDevice: () -> Void

    public init(manager: ConnectionManager, onAddDevice: @escaping () -> Void) {
        self.manager = manager
        self.onAddDevice = onAddDevice
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if let pairing = manager.activePairingPrompt {
                    MonochromeCard {
                        HStack(spacing: 14) {
                            Image(systemName: "lock.shield")
                                .font(.title2)
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Confirm NexLink Pairing on \(pairing.deviceName)")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Text("Verify this 6-digit verification code matches your Android screen, then tap Allow on your phone:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(pairing.sasCode)
                                .font(.system(.title2, design: .monospaced))
                                .fontWeight(.semibold)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                                        .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                                )
                        }
                    }
                }

                if let error = manager.lastError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: error, isError: true) {
                        manager.clearAlerts()
                    }
                } else if let success = manager.lastSuccessMessage {
                    FeedbackBanner(icon: "checkmark.circle", message: success, isError: false) {
                        manager.clearAlerts()
                    }
                }

                statusSummary

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(title: "Connected Devices", count: manager.connectedDevices.count)

                    if manager.isRefreshing && manager.devices.isEmpty {
                        MonochromeCard {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Scanning ADB transports…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if manager.connectedDevices.isEmpty {
                        MonochromeCard {
                            EmptyStateView(
                                symbol: "smartphone",
                                title: "No connected Android devices",
                                message: "Connect an Android phone over USB with debugging enabled, or pair via Wireless debugging."
                            )
                        }
                    } else {
                        ForEach(manager.connectedDevices) { device in
                            deviceCard(for: device)
                        }
                    }
                }

                if !manager.availableDevices.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(title: "Available & Recent", count: manager.availableDevices.count)
                        ForEach(manager.availableDevices) { device in
                            deviceCard(for: device)
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Overview")
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("NexLink")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("Your Android. Your Mac. One connected workspace.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    Task { await manager.refreshAll() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(manager.isRefreshing)

                Button(action: onAddDevice) {
                    Label("Add Device", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: [.command])
            }
        }
    }

    private var statusSummary: some View {
        HStack(spacing: 12) {
            summaryTile(
                title: "ADB",
                value: manager.adbPath != nil ? "Ready" : "Unavailable",
                detail: manager.adbVersion?.bridgeVersion ?? "Check Settings",
                symbol: "terminal"
            )
            summaryTile(
                title: "Discovery",
                value: manager.bonjourState.displayName,
                detail: ServiceTXTParser.serviceType,
                symbol: "dot.radiowaves.left.and.right"
            )
            summaryTile(
                title: "Connected",
                value: "\(manager.connectedDevices.count)",
                detail: "\(manager.availableDevices.count) available",
                symbol: "link"
            )
            summaryTile(
                title: "Mirroring",
                value: manager.mirroring.scrcpyPath != nil ? "Ready" : "Unavailable",
                detail: manager.mirroring.scrcpyVersion?.version.map { "scrcpy \($0)" } ?? "Install scrcpy",
                symbol: "rectangle.on.rectangle"
            )
        }
    }

    private func deviceCard(for device: Device) -> some View {
        let primarySerial = device.availableADBSerials.first?.serial
        let isMirroring = primarySerial.map { manager.mirroring.state(forSerial: $0).isActive } ?? false

        return DeviceCardView(
            device: device,
            isBusy: manager.isPerformingAction,
            isMirroring: isMirroring,
            onConnect: { Task { await manager.reconnect(device: device) } },
            onDisconnect: { Task { await manager.disconnect(device: device) } },
            onSessionAction: {
                Task {
                    if let companionId = device.companionDeviceId,
                       device.activeLayers.contains(.authenticatedSession) {
                        await manager.disconnectNexLinkSession(companionId: companionId)
                    } else {
                        await manager.connectOrPairNexLinkSession(for: device)
                    }
                }
            },
            onMirror: primarySerial.map { serial in
                {
                    if isMirroring {
                        manager.mirroring.stopMirroring(serial: serial)
                    } else {
                        let config = MirroringConfig(windowTitle: "NexLink — \(device.name)")
                        _ = try? manager.mirroring.startMirroring(serial: serial, config: config, adbPath: manager.adbPath)
                    }
                }
            }
        )
    }

    private func summaryTile(title: String, value: String, detail: String, symbol: String) -> some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(title.uppercased())
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                }
                Text(value)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if let lastUpdated = manager.lastUpdated {
                Text("Updated \(lastUpdated, style: .relative)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
