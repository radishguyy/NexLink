import SwiftUI
import NexLinkCore

public struct ConnectionsView: View {
    @Bindable public var manager: ConnectionManager
    public let onAddDevice: () -> Void

    public init(manager: ConnectionManager, onAddDevice: @escaping () -> Void) {
        self.manager = manager
        self.onAddDevice = onAddDevice
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MonochromeCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("ADB Transport Layer", systemImage: "terminal")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Spacer()
                            Text(manager.adbPath != nil ? "Available" : "Missing")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        keyValueRow("Executable", manager.adbPath ?? "Not found")
                        keyValueRow("Bridge Version", manager.adbVersion?.bridgeVersion ?? "Unavailable")
                        keyValueRow("Platform Tools", manager.adbVersion?.platformToolsVersion ?? "Unavailable")
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Bonjour Companion Discovery", systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Spacer()
                            Text(manager.bonjourState.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        keyValueRow("Service Type", ServiceTXTParser.serviceType)
                        keyValueRow("Protocol Version", ServiceTXTParser.supportedProtocolVersion)
                        keyValueRow("Scope", "Local network only (separate from ADB wireless)")
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Paired NexLink Peers (TLS 1.3 Keychain Pins)")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("Authenticated NexLink sessions verify each peer's pinned SHA-256 certificate fingerprint over TLS 1.3.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if manager.pinnedPeers.isEmpty {
                            Text("No paired NexLink peers yet. Click 'Pair TLS' on a discovered companion device.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            ForEach(manager.pinnedPeers) { peer in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peer.deviceName)
                                            .font(.callout)
                                            .fontWeight(.medium)
                                        Text("SHA-256: \(peer.serverCertFingerprint.prefix(24))…")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Unpair") {
                                        Task { await manager.unpairNexLinkPeer(deviceId: peer.id) }
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Wireless ADB Pairing & Connection")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("Wireless ADB pairing remains strictly separate from NexLink TLS companion pairing.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open Wireless Pairing Sheet", action: onAddDevice)
                            .controlSize(.small)
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Connections")
    }

    private func keyValueRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
