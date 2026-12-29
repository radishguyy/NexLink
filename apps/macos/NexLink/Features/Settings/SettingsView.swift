import SwiftUI
import NexLinkCore

public struct SettingsView: View {
    @Bindable public var manager: ConnectionManager
    @State private var draftADBPath: String = ""
    @State private var draftScrcpyPath: String = ""

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MonochromeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ADB Executable Path")
                            .font(.subheadline)
                            .fontWeight(.semibold)

                        Text("Leave empty to auto-detect `adb` from PATH and standard SDK locations.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("Auto-detect (e.g. /usr/local/bin/adb)", text: $draftADBPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))

                            Button("Apply") {
                                manager.customADBPath = draftADBPath.trimmingCharacters(in: .whitespacesAndNewlines)
                            }

                            Button("Reset") {
                                draftADBPath = ""
                                manager.customADBPath = ""
                            }
                        }

                        Text("Current status: \(manager.adbStatusMessage)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("scrcpy Executable Path")
                            .font(.subheadline)
                            .fontWeight(.semibold)

                        Text("Leave empty to auto-detect `scrcpy` from PATH or Homebrew (Apache-2.0).")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("Auto-detect (e.g. /usr/local/bin/scrcpy)", text: $draftScrcpyPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))

                            Button("Apply") {
                                manager.mirroring.customScrcpyPath = draftScrcpyPath.trimmingCharacters(in: .whitespacesAndNewlines)
                            }

                            Button("Reset") {
                                draftScrcpyPath = ""
                                manager.mirroring.customScrcpyPath = ""
                            }
                        }

                        Text("Current status: \(manager.mirroring.statusMessage)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("TLS Session Preferences")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Toggle("Auto-reconnect pinned Android peers on Bonjour discovery", isOn: $manager.autoReconnectPinnedPeers)
                            .font(.callout)
                        Text("Incoming files from TLS-paired peers save automatically to ~/Downloads/NexLink with SHA-256 verification.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                MonochromeCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Security Boundaries")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("• Local-only discovery via Bonjour (_nexlink._tcp) and local ADB.")
                        Text("• NexLink sessions use TLS 1.3 + ECDSA P-256 identity keys (0600 owner-only on macOS, AndroidKeyStore on Android).")
                        Text("• First-time pairing requires explicit 6-digit SAS code confirmation on Android.")
                        Text("• All subprocesses (adb, scrcpy) execute with explicit argument arrays (no shell interpolation).")
                        Text("• No root access or macOS security changes required.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
        .navigationTitle("Settings")
        .onAppear {
            draftADBPath = manager.customADBPath
            draftScrcpyPath = manager.mirroring.customScrcpyPath
        }
    }
}
