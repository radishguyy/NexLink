import SwiftUI
import NexLinkCore

public struct SettingsView: View {
    @Bindable public var manager: ConnectionManager
    @Binding public var appearance: AppAppearance
    public let onAddDevice: () -> Void

    @AppStorage(NexLinkPreferences.autoHideWhileMirroringKey)
    private var autoHideWhileMirroring: Bool = true

    @State private var draftADBPath: String = ""
    @State private var draftScrcpyPath: String = ""
    @State private var showDiagnostics = false

    public init(
        manager: ConnectionManager,
        appearance: Binding<AppAppearance> = .constant(.system),
        onAddDevice: @escaping () -> Void = {}
    ) {
        self.manager = manager
        self._appearance = appearance
        self.onAddDevice = onAddDevice
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Settings")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(NotionPalette.ink)
                    Text("Appearance, mirroring behavior, and paired phones.")
                        .font(.callout)
                        .foregroundStyle(NotionPalette.muted)
                }

                // Appearance
                MonochromeCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Appearance")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(NotionPalette.ink)
                            Text("Monochrome frosted-glass theme.")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                        }
                        Spacer()
                        NotionSegmentedControl(options: AppAppearance.allCases, selection: $appearance) { $0.displayName }
                    }
                }

                // Workspace & Connection
                MonochromeCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auto-hide window while mirroring")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(NotionPalette.ink)
                                Text("Hide NexLink when mirroring starts and reveal controls when hovering the top center of the screen.")
                                    .font(.caption)
                                    .foregroundStyle(NotionPalette.muted)
                            }
                            Spacer()
                            Toggle("", isOn: $autoHideWhileMirroring)
                                .labelsHidden()
                        }

                        Divider().overlay(NotionPalette.border)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auto-reconnect paired phone")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(NotionPalette.ink)
                                Text("Automatically start encrypted session on Wi-Fi.")
                                    .font(.caption)
                                    .foregroundStyle(NotionPalette.muted)
                            }
                            Spacer()
                            Toggle("", isOn: $manager.autoReconnectPinnedPeers)
                                .labelsHidden()
                        }

                        Divider().overlay(NotionPalette.border)

                        HStack {
                            Text("Paired Devices")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(NotionPalette.ink)
                            Spacer()
                            Button("Wireless ADB…", action: onAddDevice)
                                .buttonStyle(NotionButtonStyle(.ghost, compact: true))
                        }

                        if manager.pinnedPeers.isEmpty {
                            Text("No paired phones yet.")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                        } else {
                            ForEach(manager.pinnedPeers) { peer in
                                HStack {
                                    Text(peer.deviceName)
                                        .font(.callout)
                                        .foregroundStyle(NotionPalette.ink)
                                    Spacer()
                                    Button("Unpair") {
                                        Task { await manager.unpairNexLinkPeer(deviceId: peer.id) }
                                    }
                                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                                }
                            }
                        }
                    }
                }

                NotionDisclosure(
                    "Diagnostics & Paths",
                    subtitle: manager.adbPath != nil && manager.mirroring.scrcpyPath != nil ? "All tools ready" : "Check paths",
                    isExpanded: $showDiagnostics
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        statusRow("ADB", manager.adbVersion?.bridgeVersion ?? "Not found")
                        statusRow("scrcpy", manager.mirroring.scrcpyVersion?.version ?? "Not found")
                        statusRow("Discovery", "\(manager.bonjourState.displayName) (\(ServiceTXTParser.serviceType))")

                        Divider().overlay(NotionPalette.border)

                        pathEditor(
                            title: "Custom ADB Path",
                            placeholder: "Auto-detect (/usr/local/bin/adb)",
                            text: $draftADBPath,
                            onApply: { manager.customADBPath = draftADBPath.trimmingCharacters(in: .whitespacesAndNewlines) },
                            onReset: { draftADBPath = ""; manager.customADBPath = "" }
                        )

                        pathEditor(
                            title: "Custom scrcpy Path",
                            placeholder: "Auto-detect (/usr/local/bin/scrcpy)",
                            text: $draftScrcpyPath,
                            onApply: { manager.mirroring.customScrcpyPath = draftScrcpyPath.trimmingCharacters(in: .whitespacesAndNewlines) },
                            onReset: { draftScrcpyPath = ""; manager.mirroring.customScrcpyPath = "" }
                        )
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 28)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .background(NotionPalette.canvas)
        .onAppear {
            draftADBPath = manager.customADBPath
            draftScrcpyPath = manager.mirroring.customScrcpyPath
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 80, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(NotionPalette.ink)
            Spacer()
        }
    }

    private func pathEditor(
        title: String,
        placeholder: String,
        text: Binding<String>,
        onApply: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(NotionPalette.ink)
            HStack(spacing: 8) {
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                Button("Apply", action: onApply)
                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                Button("Reset", action: onReset)
                    .buttonStyle(NotionButtonStyle(.ghost, compact: true))
            }
        }
    }
}
