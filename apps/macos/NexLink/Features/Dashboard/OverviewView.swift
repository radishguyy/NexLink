import SwiftUI
import NexLinkCore

public struct OverviewView: View {
    @Bindable public var manager: ConnectionManager
    public let onAddDevice: () -> Void
    public let onNavigateCamera: (() -> Void)?
    public let onNavigateFiles: (() -> Void)?

    public init(
        manager: ConnectionManager,
        onAddDevice: @escaping () -> Void,
        onNavigateCamera: (() -> Void)? = nil,
        onNavigateFiles: (() -> Void)? = nil
    ) {
        self.manager = manager
        self.onAddDevice = onAddDevice
        self.onNavigateCamera = onNavigateCamera
        self.onNavigateFiles = onNavigateFiles
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if let error = manager.lastError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: error, isError: true) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            manager.clearAlerts()
                        }
                    }
                } else if let success = manager.lastSuccessMessage {
                    FeedbackBanner(icon: "checkmark", message: success, isError: false) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            manager.clearAlerts()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    if manager.isRefreshing && manager.devices.isEmpty {
                        MonochromeCard {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Looking for your Android device…")
                                    .font(.callout)
                                    .foregroundStyle(NotionPalette.muted)
                            }
                        }
                    } else if manager.connectedDevices.isEmpty {
                        MonochromeCard {
                            EmptyStateView(
                                symbol: "iphone",
                                title: "No device connected",
                                message: "Plug in your Android phone over USB or open NexLink on your phone over Wi-Fi."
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
                        Text("Available")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NotionPalette.muted)
                        ForEach(manager.availableDevices) { device in
                            deviceCard(for: device)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .background(NotionPalette.canvas)
        .animation(.easeInOut(duration: 0.18), value: manager.lastError)
        .animation(.easeInOut(duration: 0.18), value: manager.lastSuccessMessage)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Home")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(NotionPalette.ink)
                Text("Your Android and Mac, connected simply.")
                    .font(.callout)
                    .foregroundStyle(NotionPalette.muted)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    Task { await manager.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(manager.isRefreshing ? 360 : 0))
                        .animation(
                            manager.isRefreshing
                                ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                : .default,
                            value: manager.isRefreshing
                        )
                }
                .buttonStyle(NotionButtonStyle(.ghost, compact: true))
                .help("Refresh devices")
                .disabled(manager.isRefreshing)

                Button(action: onAddDevice) {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(NotionButtonStyle(.primary, compact: true))
                .keyboardShortcut("n", modifiers: [.command])
            }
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
            },
            onOpenCamera: onNavigateCamera,
            onOpenFiles: onNavigateFiles,
            onUnpair: device.companionDeviceId.map { id in
                { Task { await manager.unpairNexLinkPeer(deviceId: id) } }
            }
        )
    }
}
