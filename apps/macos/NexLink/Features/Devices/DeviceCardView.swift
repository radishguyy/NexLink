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
    public let onOpenCamera: (() -> Void)?
    public let onOpenFiles: (() -> Void)?
    public let onUnpair: (() -> Void)?

    @State private var showDetails = false
    @State private var isHovering = false

    public init(
        device: Device,
        isBusy: Bool = false,
        isMirroring: Bool = false,
        onConnect: @escaping () -> Void,
        onDisconnect: @escaping () -> Void,
        onSessionAction: (() -> Void)? = nil,
        onMirror: (() -> Void)? = nil,
        onOpenCamera: (() -> Void)? = nil,
        onOpenFiles: (() -> Void)? = nil,
        onUnpair: (() -> Void)? = nil
    ) {
        self.device = device
        self.isBusy = isBusy
        self.isMirroring = isMirroring
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
        self.onSessionAction = onSessionAction
        self.onMirror = onMirror
        self.onOpenCamera = onOpenCamera
        self.onOpenFiles = onOpenFiles
        self.onUnpair = onUnpair
    }

    private var isAuthenticated: Bool {
        device.activeLayers.contains(.authenticatedSession)
    }

    private var isPaired: Bool {
        device.activeLayers.contains(.nexlinkPairing)
    }

    private var hasCompanionEndpoint: Bool {
        device.companionHost != nil && device.companionPort != nil
    }

    private var primaryStatusLabel: String {
        if isMirroring { return "Mirroring" }
        if isAuthenticated { return "Connected" }
        if device.connectionState == .connected {
            return hasCompanionEndpoint && !isPaired ? "Ready to pair" : "Connected"
        }
        return device.connectionState.displayName
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "iphone")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(NotionPalette.ink)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                            .fill(NotionPalette.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                            .strokeBorder(NotionPalette.border, lineWidth: 1)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(NotionPalette.ink)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        LiveStatusDot(
                            isActive: device.connectionState == .connected || isAuthenticated,
                            isPulsing: isMirroring || device.connectionState == .connecting
                        )
                        Text(primaryStatusLabel)
                            .font(.caption)
                            .foregroundStyle(NotionPalette.muted)
                    }
                }

                Spacer()

                Menu {
                    Button(showDetails ? "Hide Details" : "Show Details") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showDetails.toggle()
                        }
                    }

                    if let onSessionAction, hasCompanionEndpoint {
                        if isAuthenticated {
                            Button("End TLS Session", action: onSessionAction)
                        } else if isPaired {
                            Button("Start TLS Session", action: onSessionAction)
                        } else {
                            Button("Pair Device", action: onSessionAction)
                        }
                    }

                    if device.connectionState == .connected, device.wifiSerial != nil {
                        Button("Disconnect Wi-Fi", action: onDisconnect)
                    }

                    if let onUnpair, isPaired {
                        Divider()
                        Button("Unpair", role: .destructive, action: onUnpair)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.callout)
                        .foregroundStyle(NotionPalette.muted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28)
            }

            // Focused, minimal primary actions row.
            HStack(spacing: 8) {
                if device.connectionState == .connected || isAuthenticated {
                    if let onSessionAction, hasCompanionEndpoint, !isAuthenticated {
                        Button(isPaired ? "Connect Session" : "Pair", action: onSessionAction)
                            .buttonStyle(NotionButtonStyle(.primary, compact: true))
                            .disabled(isBusy)
                    }

                    if let onMirror, device.connectionState == .connected, !device.availableADBSerials.isEmpty {
                        let usePrimary = isAuthenticated || !hasCompanionEndpoint
                        Button {
                            onMirror()
                        } label: {
                            Label(isMirroring ? "Stop Mirror" : "Mirror", systemImage: "rectangle.on.rectangle")
                        }
                        .buttonStyle(NotionButtonStyle(usePrimary ? .primary : .secondary, compact: true))
                        .disabled(isBusy)
                    }

                    if let onOpenCamera, isAuthenticated {
                        Button {
                            onOpenCamera()
                        } label: {
                            Label("Camera", systemImage: "video")
                        }
                        .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                    }

                    if let onOpenFiles, isAuthenticated {
                        Button {
                            onOpenFiles()
                        } label: {
                            Label("Files", systemImage: "arrow.up.arrow.down.doc")
                        }
                        .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                    }
                } else if device.connectionState.isActionableConnect {
                    Button("Reconnect", action: onConnect)
                        .buttonStyle(NotionButtonStyle(.primary, compact: true))
                        .disabled(isBusy)
                }

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Details")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(showDetails ? 90 : 0))
                    }
                }
                .buttonStyle(NotionButtonStyle(.ghost, compact: true))
            }

            if showDetails {
                VStack(alignment: .leading, spacing: 6) {
                    Divider().overlay(NotionPalette.border)
                    detailRow("Model", "\(device.manufacturer) \(device.model) · \(device.osVersion)")
                    if let serialSummary = serialDisplayText {
                        detailRow("Address", serialSummary)
                    }
                    if let latency = device.sessionLatencyMs {
                        detailRow("Latency", "\(latency) ms (TLS 1.3)")
                    }
                    if !device.activeLayers.isEmpty {
                        detailRow("Layers", sortedLayers.map(\.displayName).joined(separator: " · "))
                    }
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let error = device.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(NotionPalette.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .fill(NotionPalette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                .strokeBorder(isHovering ? NotionPalette.strongBorder : NotionPalette.border, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.14), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(NotionPalette.ink)
                .textSelection(.enabled)
                .lineLimit(1)
            Spacer()
        }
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
