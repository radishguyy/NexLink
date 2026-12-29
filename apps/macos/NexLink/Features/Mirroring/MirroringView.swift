import SwiftUI
import NexLinkCore

public struct MirroringView: View {
    @Bindable public var manager: ConnectionManager
    public let onHideToTopBar: (() -> Void)?
    public let onConnectPhone: (() -> Void)?

    @AppStorage(NexLinkPreferences.autoHideWhileMirroringKey)
    private var autoHideWhileMirroring: Bool = true

    @State private var selectedSerial: String = ""
    @State private var config = MirroringConfig()
    @State private var showOptions = false
    @State private var showLogs = false
    @State private var localError: String?

    public init(
        manager: ConnectionManager,
        onHideToTopBar: (() -> Void)? = nil,
        onConnectPhone: (() -> Void)? = nil
    ) {
        self.manager = manager
        self.onHideToTopBar = onHideToTopBar
        self.onConnectPhone = onConnectPhone
    }

    private var mirrorableTargets: [(label: String, transportLabel: String, serial: String, deviceName: String)] {
        var targets: [(String, String, String, String)] = []
        for device in manager.connectedDevices {
            for entry in device.availableADBSerials {
                let label = "\(device.name) (\(entry.transport.displayName))"
                targets.append((label, entry.transport.displayName, entry.serial, device.name))
            }
        }
        return targets
    }

    public var body: some View {
        let activeState = manager.mirroring.state(forSerial: selectedSerial)
        let isRunning = activeState.isActive
        let activeTarget = mirrorableTargets.first(where: { $0.serial == selectedSerial })

        VStack(spacing: 0) {
            if let localError {
                FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                    self.localError = nil
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
            }

            Spacer(minLength: 16)

            HeroGlyphBadge(
                symbol: "rectangle.on.rectangle",
                isConnected: !mirrorableTargets.isEmpty,
                isPulsing: isRunning
            )
            .padding(.bottom, 16)

            Text(heroTitle(activeTargetName: activeTarget?.deviceName, isRunning: isRunning))
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NotionPalette.ink)
                .padding(.bottom, 6)

            Text(heroSubtitle(isRunning: isRunning))
                .font(.callout)
                .foregroundStyle(NotionPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(.bottom, 18)

            // Secondary capsule controls
            HStack(spacing: 8) {
                if mirrorableTargets.count > 1 {
                    ForEach(mirrorableTargets, id: \.serial) { target in
                        HeroPillButton(
                            target.transportLabel,
                            symbol: target.transportLabel == "USB" ? "cable.connector" : "wifi",
                            isSelected: selectedSerial == target.serial
                        ) {
                            if !isRunning {
                                selectedSerial = target.serial
                            }
                        }
                        .disabled(isRunning)
                    }
                }

                if isRunning, let onHideToTopBar {
                    HeroPillButton("Hide Window", symbol: "menubar.arrow.up.rectangle", action: onHideToTopBar)
                }

                HeroPillButton("Options", symbol: "slider.horizontal.3", isSelected: showOptions) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showOptions.toggle()
                        if showOptions { showLogs = false }
                    }
                }

                if !manager.mirroring.recentLogLines.isEmpty {
                    HeroPillButton("Logs", symbol: "terminal", isSelected: showLogs) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showLogs.toggle()
                            if showLogs { showOptions = false }
                        }
                    }
                }
            }

            if showOptions {
                optionsPanel(isRunning: isRunning)
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if showLogs, !manager.mirroring.recentLogLines.isEmpty {
                logsPanel
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Spacer(minLength: 16)

            if mirrorableTargets.isEmpty, let onConnectPhone {
                HeroActionButton(
                    title: "Connect",
                    isActiveStop: false,
                    isDisabled: false,
                    action: onConnectPhone
                )
                .padding(.bottom, 26)
            } else {
                HeroActionButton(
                    title: isRunning ? "Stop" : "Mirror",
                    isActiveStop: isRunning,
                    isDisabled: !isRunning && (mirrorableTargets.isEmpty || manager.mirroring.scrcpyPath == nil || selectedSerial.isEmpty)
                ) {
                    if isRunning {
                        manager.mirroring.stopMirroring(serial: selectedSerial)
                    } else {
                        startSelectedMirror()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 26)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionPalette.canvas)
        .onAppear { syncDefaultSelection() }
        .onChange(of: mirrorableTargets.map(\.serial)) { _, _ in syncDefaultSelection() }
    }

    private func heroTitle(activeTargetName: String?, isRunning: Bool) -> String {
        if mirrorableTargets.isEmpty {
            return "Screen Mirroring"
        }
        let name = activeTargetName ?? "Android Phone"
        return isRunning ? "Mirroring \(name)" : name
    }

    private func heroSubtitle(isRunning: Bool) -> String {
        if mirrorableTargets.isEmpty {
            return "Connect your Android phone over USB or Wi-Fi from Home to begin."
        }
        if isRunning {
            return autoHideWhileMirroring
                ? "Hover the top center of your Mac screen anytime for controls."
                : "Live control active (\(config.maxSize.displayName) · \(config.maxFPS.displayName))."
        }
        return "Control your phone with Mac mouse and keyboard · \(config.maxSize.displayName) · \(config.maxFPS.displayName)"
    }

    private func optionsPanel(isRunning: Bool) -> some View {
        MonochromeCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                optionRow("Resolution") {
                    NotionSegmentedControl(options: MirroringMaxSize.allCases, selection: $config.maxSize) { $0.displayName }
                        .disabled(isRunning)
                }
                optionRow("Frame Rate") {
                    NotionSegmentedControl(options: MirroringMaxFPS.allCases, selection: $config.maxFPS) { $0.displayName }
                        .disabled(isRunning)
                }
                optionRow("Bitrate") {
                    NotionSegmentedControl(options: MirroringBitRate.allCases, selection: $config.bitRate) { $0.displayName }
                        .disabled(isRunning)
                }

                Divider().overlay(NotionPalette.border)

                Toggle("Auto-hide NexLink window while mirroring (show on top hover)", isOn: $autoHideWhileMirroring)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(NotionPalette.ink)

                HStack(spacing: 14) {
                    Toggle("Borderless", isOn: $config.borderless)
                        .disabled(isRunning)
                    Toggle("Stay awake", isOn: $config.stayAwake)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Screen off", isOn: $config.turnScreenOff)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Always on top", isOn: $config.alwaysOnTop)
                        .disabled(isRunning)
                }
                .font(.caption)
                .foregroundStyle(NotionPalette.ink)
            }
        }
        .frame(maxWidth: 480)
    }

    private var logsPanel: some View {
        MonochromeCard(padding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(manager.mirroring.recentLogLines.suffix(6).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(NotionPalette.muted)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: 480)
    }

    private func optionRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 80, alignment: .leading)
            control()
            Spacer()
        }
    }

    private func syncDefaultSelection() {
        if mirrorableTargets.contains(where: { $0.serial == selectedSerial }) {
            return
        }
        selectedSerial = mirrorableTargets.first?.serial ?? ""
    }

    private func startSelectedMirror() {
        localError = nil
        var launchConfig = config
        if let match = mirrorableTargets.first(where: { $0.serial == selectedSerial }) {
            launchConfig.windowTitle = "NexLink — \(match.deviceName)"
        }
        do {
            try manager.mirroring.startMirroring(
                serial: selectedSerial,
                config: launchConfig,
                adbPath: manager.adbPath
            )
        } catch {
            localError = error.localizedDescription
            showLogs = true
        }
    }
}
