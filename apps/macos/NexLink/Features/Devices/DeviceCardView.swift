import SwiftUI
import NexLinkCore

public struct DeviceCardView: View {
    public let device: Device
    public let isBusy: Bool
    public let isMirroring: Bool
    public let onConnect: () -> Void
    public let onDisconnect: () -> Void
    public let onSessionAction: (() -> Void)?
    public let onMirror: (() -> Void)?

    public init(
        device: Device,
        isBusy: Bool = false,
        isMirroring: Bool = false,
        onConnect: @escaping () -> Void,
        onDisconnect: @escaping () -> Void,
        onSessionAction: (() -> Void)? = nil,
        onMirror: (() -> Void)? = nil
    ) {
        self.device = device
        self.isBusy = isBusy
        self.isMirroring = isMirroring
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
        self.onSessionAction = onSessionAction
        self.onMirror = onMirror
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

                HStack(spacing: 10) {
                    ForEach(displayedTransports, id: \.rawValue) { transport in
                        Label(transport.displayName, systemImage: transport.sfSymbol)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let serialSummary = serialDisplayText {
                        Text(serialSummary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if let latency = device.sessionLatencyMs {
                        Text("\(latency) ms")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Text(device.lastSeen, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    if let onMirror, device.connectionState == .connected, !device.availableADBSerials.isEmpty {
                        Button(isMirroring ? "Stop Mirror" : "Mirror", action: onMirror)
                            .controlSize(.small)
                            .disabled(isBusy)
                    }

                    if let onSessionAction, device.companionHost != nil, device.companionPort != nil {
                        let sessionActive = device.activeLayers.contains(.authenticatedSession)
                        let isPaired = device.activeLayers.contains(.nexlinkPairing)
                        Button(sessionActive ? "End Session" : (isPaired ? "Start Session" : "Pair TLS"), action: onSessionAction)
                            .controlSize(.small)
                            .disabled(isBusy)
                    }

                    if device.connectionState == .connected {
                        if device.wifiSerial != nil {
                            Button("Disconnect Wi-Fi", action: onDisconnect)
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
                                .foregroundStyle(layer == .authenticatedSession ? .primary : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(
                                            Color.primary.opacity(layer == .authenticatedSession ? 0.35 : 0.14),
                                            lineWidth: 1
                                        )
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

    private var displayedTransports: [ConnectionType] {
        let order: [ConnectionType] = [.usb, .wifi, .bonjour, .unknown]
        let list = order.filter { device.availableTransports.contains($0) && $0 != .bonjour }
        return list.isEmpty ? [device.connectionType] : list
    }

    private var serialDisplayText: String? {
        if let usb = device.usbSerial, let wifi = device.wifiSerial, usb != wifi {
            return "\(usb) · \(wifi)"
        }
        if let serial = device.adbSerial {
            return serial
        }
        if let host = device.companionHost ?? device.endpointHost {
            let port = (device.companionPort ?? device.endpointPort).map { ":\($0)" } ?? ""
            return "\(host)\(port)"
        }
        return nil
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
