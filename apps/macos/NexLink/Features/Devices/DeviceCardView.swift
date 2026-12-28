import SwiftUI
import NexLinkCore

public struct DeviceCardView: View {
    public let device: Device
    public let isBusy: Bool
    public let onConnect: () -> Void
    public let onDisconnect: () -> Void

    public init(
        device: Device,
        isBusy: Bool = false,
        onConnect: @escaping () -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        self.device = device
        self.isBusy = isBusy
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
    }

    public var body: some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: device.connectionType.sfSymbol)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                                .fill(Color.primary.opacity(0.06))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name)
                            .font(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("\(device.manufacturer) · \(device.model) · \(device.osVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    StatusBadge(state: device.connectionState)
                }

                Divider()
                    .opacity(0.4)

                HStack(spacing: 14) {
                    Label(device.connectionType.displayName, systemImage: device.connectionType.sfSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let serial = device.adbSerial {
                        Text(serial)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let host = device.endpointHost {
                        let portText = device.endpointPort.map { ":\($0)" } ?? ""
                        Text("\(host)\(portText)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text(device.lastSeen, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    if device.connectionState == .connected {
                        if device.connectionType == .wifi {
                            Button("Disconnect", action: onDisconnect)
                                .controlSize(.small)
                                .disabled(isBusy)
                        }
                    } else if device.connectionState.isActionableConnect {
                        Button("Connect", action: onConnect)
                            .controlSize(.small)
                            .disabled(isBusy)
                    }
                }

                if !device.activeLayers.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(sortedLayers, id: \.rawValue) { layer in
                            Text(layer.displayName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                                )
                        }
                    }
                }

                if let error = device.lastError, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var sortedLayers: [ConnectionLayer] {
        let order: [ConnectionLayer] = [.discovery, .adbConnection, .nexlinkPairing, .authenticatedSession]
        return order.filter { device.activeLayers.contains($0) }
    }
}

#if DEBUG
struct DeviceCardView_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 12) {
            ForEach(Device.makePreviewDevices()) { device in
                DeviceCardView(device: device, onConnect: {}, onDisconnect: {})
            }
        }
        .padding()
        .frame(width: 560)
    }
}
#endif
