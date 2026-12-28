import SwiftUI
import NexLinkCore

public struct MirroringView: View {
    @Bindable public var manager: ConnectionManager

    @State private var selectedSerial: String = ""
    @State private var config = MirroringConfig()
    @State private var localError: String?

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    private var mirrorableTargets: [(label: String, serial: String, deviceName: String)] {
        var targets: [(String, String, String)] = []
        for device in manager.connectedDevices {
            for entry in device.availableADBSerials {
                let label = "\(device.name) — \(entry.transport.displayName) (\(entry.serial))"
                targets.append((label, entry.serial, device.name))
            }
        }
        return targets
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if let localError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                        self.localError = nil
                    }
                }

                scrcpyStatusCard

                if mirrorableTargets.isEmpty {
                    MonochromeCard {
                        EmptyStateView(
                            symbol: "rectangle.on.rectangle.slash",
                            title: "No ADB-connected devices ready for mirroring",
                            message: "Connect an Android device via USB or Wireless ADB first. Multiple devices and transports are supported."
                        )
                    }
                } else {
                    targetAndControlsCard
                }

                if !manager.mirroring.recentLogLines.isEmpty {
                    MonochromeCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("RECENT SCRCPY OUTPUT")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            ForEach(Array(manager.mirroring.recentLogLines.suffix(8).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Mirroring")
        .onAppear {
            syncDefaultSelection()
        }
        .onChange(of: mirrorableTargets.map(\.serial)) { _, _ in
            syncDefaultSelection()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Screen Mirroring & Control")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("Powered by local scrcpy (Apache-2.0). Mouse and keyboard control enabled unless Read-Only is selected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Refresh") {
                Task { await manager.refreshAll() }
            }
            .controlSize(.small)
        }
    }

    private var scrcpyStatusCard: some View {
        MonochromeCard {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("scrcpy Engine", systemImage: "rectangle.on.rectangle")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text(manager.mirroring.scrcpyPath ?? manager.mirroring.statusMessage)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Text(manager.mirroring.scrcpyVersion?.version.map { "v\($0)" } ?? "Unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var targetAndControlsCard: some View {
        let activeState = manager.mirroring.state(forSerial: selectedSerial)
        let isRunning = activeState.isActive

        return MonochromeCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("TARGET & QUALITY")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)

                Picker("Device Target", selection: $selectedSerial) {
                    ForEach(mirrorableTargets, id: \.serial) { target in
                        Text(target.label).tag(target.serial)
                    }
                }
                .disabled(isRunning)

                HStack(spacing: 16) {
                    Picker("Resolution", selection: $config.maxSize) {
                        ForEach(MirroringMaxSize.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .disabled(isRunning)

                    Picker("Frame Rate", selection: $config.maxFPS) {
                        ForEach(MirroringMaxFPS.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .disabled(isRunning)

                    Picker("Bitrate", selection: $config.bitRate) {
                        ForEach(MirroringBitRate.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .disabled(isRunning)
                }

                Divider().opacity(0.4)

                HStack(spacing: 18) {
                    Toggle("Stay Awake", isOn: $config.stayAwake)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Turn Screen Off", isOn: $config.turnScreenOff)
                        .disabled(isRunning || config.readOnly)
                    Toggle("Read-Only", isOn: $config.readOnly)
                        .disabled(isRunning)
                    Toggle("Always On Top", isOn: $config.alwaysOnTop)
                        .disabled(isRunning)
                }
                .font(.caption)

                Divider().opacity(0.4)

                HStack {
                    Text(activeState.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isRunning {
                        Button("Stop Mirroring") {
                            manager.mirroring.stopMirroring(serial: selectedSerial)
                        }
                    } else {
                        Button("Start Mirroring") {
                            startSelectedMirror()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(manager.mirroring.scrcpyPath == nil || selectedSerial.isEmpty)
                    }
                }
            }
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
        }
    }
}
