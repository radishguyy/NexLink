import SwiftUI
import NexLinkCore

public struct OverviewView: View {
    @Bindable public var manager: ConnectionManager
    public let onAddDevice: () -> Void
    public let onNavigateCamera: (() -> Void)?
    public let onNavigateFiles: (() -> Void)?

    @State private var selectedDeviceID: String = ""
    @State private var showDetails: Bool = false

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

    private var orderedDevices: [Device] {
        manager.connectedDevices + manager.availableDevices
    }

    private var focusedDevice: Device? {
        if let match = orderedDevices.first(where: { $0.id == selectedDeviceID }) {
            return match
        }
        return orderedDevices.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            topUtilityBar
                .padding(.horizontal, 26)
                .padding(.top, 16)

            if let error = manager.lastError {
                FeedbackBanner(icon: "exclamationmark.triangle", message: error, isError: true) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        manager.clearAlerts()
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
            } else if let success = manager.lastSuccessMessage {
                FeedbackBanner(icon: "checkmark", message: success, isError: false) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        manager.clearAlerts()
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
            }

            if let device = focusedDevice {
                deviceHeroStage(for: device)
            } else {
                emptyHeroStage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionPalette.canvas)
        .onAppear { syncFocusedSelection() }
        .onChange(of: orderedDevices.map(\.id)) { _, _ in syncFocusedSelection() }
        .animation(.easeInOut(duration: 0.18), value: manager.lastError)
        .animation(.easeInOut(duration: 0.18), value: manager.lastSuccessMessage)
    }

    // MARK: - Top Utility Bar

    private var topUtilityBar: some View {
        HStack(spacing: 8) {
            if orderedDevices.count > 1 {
                HStack(spacing: 6) {
                    ForEach(orderedDevices) { item in
                        HeroPillButton(
                            item.name,
                            symbol: item.connectionState == .connected ? "iphone" : "iphone.slash",
                            isSelected: focusedDevice?.id == item.id
                        ) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedDeviceID = item.id
                                showDetails = false
                            }
                        }
                    }
                }
            }

            Spacer()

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

            HeroPillButton("Add Phone", symbol: "plus", action: onAddDevice)
                .keyboardShortcut("n", modifiers: [.command])
        }
    }

    // MARK: - Empty / Welcome Hero Stage

    private var emptyHeroStage: some View {
        VStack(spacing: 0) {
            Spacer()

            HeroGlyphBadge(
                symbol: "iphone.radiowaves.left.and.right",
                isConnected: false,
                isPulsing: manager.isRefreshing
            )
            .padding(.bottom, 18)

            Text("Welcome to NexLink")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NotionPalette.ink)
                .padding(.bottom, 6)

            Text(
                manager.isRefreshing
                    ? "Scanning USB and local Wi-Fi for your Android phone…"
                    : "Plug in over USB or open NexLink on your Android phone over Wi-Fi."
            )
            .font(.callout)
            .foregroundStyle(NotionPalette.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding(.bottom, 18)

            HeroPillButton("Connect via Wi-Fi IP…", symbol: "wifi", action: onAddDevice)

            Spacer()

            HeroActionButton(
                title: "Scan",
                symbol: nil,
                isActiveStop: false,
                isDisabled: manager.isRefreshing
            ) {
                Task { await manager.refreshAll() }
            }
            .padding(.bottom, 26)
        }
        .padding(.horizontal, 32)
    }

    // MARK: - Focused Device Hero Stage

    private func deviceHeroStage(for device: Device) -> some View {
        let primarySerial = device.availableADBSerials.first?.serial
        let isMirroring = primarySerial.map { manager.mirroring.state(forSerial: $0).isActive } ?? false
        let isAuthenticated = device.activeLayers.contains(.authenticatedSession)
        let isPaired = device.activeLayers.contains(.nexlinkPairing)
        let hasCompanion = device.companionHost != nil && device.companionPort != nil
        let isConnected = device.connectionState == .connected || isAuthenticated

        return VStack(spacing: 0) {
            Spacer(minLength: 14)

            HeroGlyphBadge(
                symbol: isMirroring ? "rectangle.on.rectangle" : "iphone",
                isConnected: isConnected,
                isPulsing: isMirroring || device.connectionState == .connecting
            )
            .padding(.bottom, 16)

            Text(device.name)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NotionPalette.ink)
                .lineLimit(1)
                .padding(.bottom, 6)

            HStack(spacing: 7) {
                LiveStatusDot(
                    isActive: isConnected,
                    isPulsing: isMirroring || device.connectionState == .connecting
                )
                Text(subtitleText(for: device, isMirroring: isMirroring, isAuthenticated: isAuthenticated, isPaired: isPaired, hasCompanion: hasCompanion))
                    .font(.callout)
                    .foregroundStyle(NotionPalette.muted)
                    .lineLimit(1)
            }
            .padding(.bottom, 18)

            // Focused secondary capsule bar
            HStack(spacing: 8) {
                if hasCompanion && !isAuthenticated {
                    HeroPillButton(
                        isPaired ? "Start Session" : "Pair Wi-Fi",
                        symbol: "lock"
                    ) {
                        Task { await manager.connectOrPairNexLinkSession(for: device) }
                    }
                    .disabled(manager.isPerformingAction)
                }

                if isAuthenticated, let onNavigateCamera {
                    HeroPillButton("Camera", symbol: "video", action: onNavigateCamera)
                }

                if isAuthenticated, let onNavigateFiles {
                    HeroPillButton("Files", symbol: "arrow.up.arrow.down.doc", action: onNavigateFiles)
                }

                HeroPillButton("Details", symbol: "info.circle", isSelected: showDetails) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showDetails.toggle()
                    }
                }

                deviceOverflowMenu(
                    device: device,
                    isAuthenticated: isAuthenticated,
                    isPaired: isPaired,
                    hasCompanion: hasCompanion
                )
            }

            if showDetails {
                compactDetailsCard(for: device)
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Spacer(minLength: 16)

            primaryHeroCTA(
                for: device,
                primarySerial: primarySerial,
                isMirroring: isMirroring,
                isAuthenticated: isAuthenticated,
                isPaired: isPaired,
                hasCompanion: hasCompanion
            )
            .padding(.bottom, 26)
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private func primaryHeroCTA(
        for device: Device,
        primarySerial: String?,
        isMirroring: Bool,
        isAuthenticated: Bool,
        isPaired: Bool,
        hasCompanion: Bool
    ) -> some View {
        if let serial = primarySerial, device.connectionState == .connected {
            HeroActionButton(
                title: isMirroring ? "Stop" : "Mirror",
                isActiveStop: isMirroring,
                isDisabled: manager.isPerformingAction || manager.mirroring.scrcpyPath == nil
            ) {
                if isMirroring {
                    manager.mirroring.stopMirroring(serial: serial)
                } else {
                    let config = MirroringConfig(windowTitle: "NexLink — \(device.name)")
                    _ = try? manager.mirroring.startMirroring(serial: serial, config: config, adbPath: manager.adbPath)
                }
            }
        } else if hasCompanion && !isAuthenticated {
            HeroActionButton(
                title: isPaired ? "Connect" : "Pair",
                isActiveStop: false,
                isDisabled: manager.isPerformingAction
            ) {
                Task { await manager.connectOrPairNexLinkSession(for: device) }
            }
        } else if device.connectionState.isActionableConnect {
            HeroActionButton(
                title: "Connect",
                isActiveStop: false,
                isDisabled: manager.isPerformingAction
            ) {
                Task { await manager.reconnect(device: device) }
            }
        } else {
            HeroActionButton(
                title: "Scan",
                isActiveStop: false,
                isDisabled: manager.isRefreshing
            ) {
                Task { await manager.refreshAll() }
            }
        }
    }

    private func deviceOverflowMenu(
        device: Device,
        isAuthenticated: Bool,
        isPaired: Bool,
        hasCompanion: Bool
    ) -> some View {
        Menu {
            if hasCompanion {
                if isAuthenticated, let companionId = device.companionDeviceId {
                    Button("End TLS Session") {
                        Task { await manager.disconnectNexLinkSession(companionId: companionId) }
                    }
                } else {
                    Button(isPaired ? "Start TLS Session" : "Pair Device") {
                        Task { await manager.connectOrPairNexLinkSession(for: device) }
                    }
                }
            }

            if device.connectionState == .connected, device.wifiSerial != nil {
                Button("Disconnect Wi-Fi ADB") {
                    Task { await manager.disconnect(device: device) }
                }
            }

            if isPaired, let companionId = device.companionDeviceId {
                Divider()
                Button("Unpair Phone", role: .destructive) {
                    Task { await manager.unpairNexLinkPeer(deviceId: companionId) }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NotionPalette.ink)
                .frame(width: 28, height: 26)
                .background(Capsule().fill(NotionPalette.surface))
                .overlay(Capsule().strokeBorder(NotionPalette.border, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30)
    }

    private func compactDetailsCard(for device: Device) -> some View {
        MonochromeCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                detailRow("Device", "\(device.manufacturer) \(device.model) · \(device.osVersion)")
                if let endpoint = endpointSummary(for: device) {
                    detailRow("Endpoint", endpoint)
                }
                if let latency = device.sessionLatencyMs {
                    detailRow("Session", "Encrypted TLS 1.3 · \(latency) ms")
                }
            }
        }
        .frame(maxWidth: 420)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(NotionPalette.ink)
                .lineLimit(1)
                .textSelection(.enabled)
            Spacer()
        }
    }

    private func endpointSummary(for device: Device) -> String? {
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

    private func subtitleText(
        for device: Device,
        isMirroring: Bool,
        isAuthenticated: Bool,
        isPaired: Bool,
        hasCompanion: Bool
    ) -> String {
        if isMirroring {
            return "Mirroring live · Hover top center of screen for controls"
        }
        if isAuthenticated && device.connectionState == .connected {
            return "Connected · Ready for Mirror, Camera, and Files"
        }
        if isAuthenticated {
            return "Encrypted Wi-Fi session active · Ready for Camera and Files"
        }
        if device.connectionState == .connected {
            return hasCompanion && !isPaired
                ? "Connected via \(device.connectionType.displayName) · Pair Wi-Fi for Camera & Files"
                : "Connected via \(device.connectionType.displayName) · Ready to mirror"
        }
        return "\(device.connectionState.displayName) · Click Connect to resume"
    }

    private func syncFocusedSelection() {
        if orderedDevices.contains(where: { $0.id == selectedDeviceID }) {
            return
        }
        selectedDeviceID = orderedDevices.first?.id ?? ""
    }
}
