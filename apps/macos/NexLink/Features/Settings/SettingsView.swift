import SwiftUI
import NexLinkCore

public struct SettingsView: View {
    @Bindable public var manager: ConnectionManager
    @State private var draftADBPath: String = ""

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
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Security Boundaries (Milestone 1)")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("• Local-only discovery via Bonjour (_nexlink._tcp) and local ADB.")
                        Text("• Pairing codes are never logged or persisted in plaintext.")
                        Text("• Subprocesses execute with explicit argument arrays (no shell interpolation).")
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
        }
    }
}
