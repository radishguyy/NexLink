import SwiftUI
import NexLinkCore

public struct DevicesView: View {
    @Bindable public var manager: ConnectionManager
    public let onAddDevice: () -> Void

    public init(manager: ConnectionManager, onAddDevice: @escaping () -> Void) {
        self.manager = manager
        self.onAddDevice = onAddDevice
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("All Detected Devices")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Spacer()
                    Button("Refresh") {
                        Task { await manager.refreshAll() }
                    }
                    .controlSize(.small)
                    .disabled(manager.isRefreshing)

                    Button("Add Device", action: onAddDevice)
                        .controlSize(.small)
                }

                if manager.devices.isEmpty {
                    MonochromeCard {
                        EmptyStateView(
                            symbol: "cable.connector.slash",
                            title: "No devices detected",
                            message: "Attach an Android device via USB or advertise NexLink from the Android companion app."
                        )
                    }
                } else {
                    ForEach(manager.devices) { device in
                        DeviceCardView(
                            device: device,
                            isBusy: manager.isPerformingAction,
                            onConnect: { Task { await manager.reconnect(device: device) } },
                            onDisconnect: { Task { await manager.disconnect(device: device) } }
                        )
                    }
                }

                Divider().opacity(0.4)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Saved Trusted Metadata")
                        .font(.subheadline)
                        .fontWeight(.semibold)

                    Text("Stores non-secret device metadata only (no pairing codes or credentials).")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if manager.trustedDevices.isEmpty {
                        MonochromeCard {
                            Text("No saved wireless device metadata yet.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(manager.trustedDevices) { record in
                            MonochromeCard {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.name)
                                            .font(.body)
                                            .fontWeight(.medium)
                                        Text("\(record.manufacturer) · \(record.model) · \(record.osVersion)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let host = record.preferredHost, let port = record.lastConnectionPort {
                                            Text("\(host):\(port)")
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    Spacer()
                                    if let host = record.preferredHost, let port = record.lastConnectionPort {
                                        Button("Connect") {
                                            Task {
                                                _ = await manager.connectWirelessDevice(
                                                    host: host,
                                                    connectionPortString: String(port)
                                                )
                                            }
                                        }
                                        .controlSize(.small)
                                    }
                                    Button("Remove") {
                                        Task { await manager.removeTrustedDevice(id: record.id) }
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Devices")
    }
}
