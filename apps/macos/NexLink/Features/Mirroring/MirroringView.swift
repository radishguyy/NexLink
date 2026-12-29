import SwiftUI
import NexLinkCore

public struct MirroringView: View {
    @Bindable public var manager: ConnectionManager

    @State private var selectedSerial: String = ""
    @State private var config = MirroringConfig()
    @State private var showOptions = false
    @State private var showLogs = false
    @State private var localError: String?

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    private var mirrorableTargets: [(label: String, serial: String, deviceName: String)] {
        var targets: [(String, String, String)] = []
        for device in manager.connectedDevices {
            for entry in device.availableADBSerials {
                let label = "\(device.name) (\(entry.transport.displayName))"
                targets.append((label, entry.serial, device.name))
            }
        }
        return targets
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mirror")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(NotionPalette.ink)
                    Text("Control your Android screen with Mac mouse and keyboard.")
                        .font(.callout)
                        .foregroundStyle(NotionPalette.muted)
                }

                if let localError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                        self.localError = nil
                    }
                }

                if mirrorableTargets.isEmpty {
                    MonochromeCard {
                        EmptyStateView(
                            symbol: "rectangle.on.rectangle.slash",
                            title: "No phone connected",
                            message: "Connect your Android device over USB or Wi-Fi from Home to start mirroring."
                        )
                    }
                } else {
                    mainControlCard
                    optionsDisclosure

                    if !manager.mirroring.recentLogLines.isEmpty {
                        NotionDisclosure("Logs", isExpanded: $showLogs) {
                            ForEach(Array(manager.mirroring.recentLogLines.suffix(8).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(NotionPalette.muted)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .background(NotionPalette.canvas)
        .onAppear { syncDefaultSelection() }
        .onChange(of: mirrorableTargets.map(\.serial)) { _, _ in syncDefaultSelection() }
    }

    private var mainControlCard: some View {
        let activeState = manager.mirroring.state(forSerial: selectedSerial)
        let isRunning = activeState.isActive
        let activeTargetName = mirrorableTargets.first(where: { $0.serial == selectedSerial })?.label ?? "Android Device"

        return MonochromeCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.title3)
                        .foregroundStyle(NotionPalette.ink)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(activeTargetName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(NotionPalette.ink)
                        HStack(spacing: 6) {
                            LiveStatusDot(isActive: isRunning, isPulsing: isRunning)
                            Text(activeState.displayName)
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                        }
                    }

                    Spacer()

                    if isRunning {
                        Button("Stop") {
                            manager.mirroring.stopMirroring(serial: selectedSerial)
                        }
                        .buttonStyle(NotionButtonStyle(.secondary))
                    } else {
                        Button("Start Mirroring") {
                            startSelectedMirror()
                        }
                        .buttonStyle(NotionButtonStyle(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(manager.mirroring.scrcpyPath == nil || selectedSerial.isEmpty)
                    }
                }

                if mirrorableTargets.count > 1 {
                    Divider().overlay(NotionPalette.border)
                    Picker("Connection", selection: $selectedSerial) {
                        ForEach(mirrorableTargets, id: \.serial) { target in
                            Text(target.label).tag(target.serial)
                        }
                    }
                    .disabled(isRunning)
                }
            }
        }
    }

    private var optionsDisclosure: some View {
        let isRunning = manager.mirroring.state(forSerial: selectedSerial).isActive
        return NotionDisclosure(
            "Options",
            subtitle: "\(config.maxSize.displayName) · \(config.maxFPS.displayName) · \(config.bitRate.displayName)",
            isExpanded: $showOptions
        ) {
            VStack(alignment: .leading, spacing: 12) {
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

                HStack(spacing: 18) {
                    Toggle("Stay awake", isOn: $config.stayAwake)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Screen off", isOn: $config.turnScreenOff)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Read-only", isOn: $config.readOnly)
                        .disabled(isRunning)
                    Toggle("Always on top", isOn: $config.alwaysOnTop)
                        .disabled(isRunning)
                }
                .font(.caption)
                .foregroundStyle(NotionPalette.ink)
            }
        }
    }

    private func optionRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 84, alignment: .leading)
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
