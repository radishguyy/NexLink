import SwiftUI
import NexLinkCore

public struct AddDeviceSheet: View {
    @Bindable public var manager: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var host: String = ""
    @State private var pairingPort: String = ""
    @State private var pairingCode: String = ""
    @State private var connectionPort: String = ""
    @State private var localValidationError: String?

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Android Device")
                        .font(.title3)
                        .fontWeight(.semibold)
                    Text("Connect over USB or pair using Android Wireless debugging.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            MonochromeCard {
                HStack(spacing: 12) {
                    Image(systemName: "cable.connector")
                        .font(.title3)
                        .foregroundStyle(.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("USB Connection")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("Enable USB debugging on your Android phone and plug it in. It will appear automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Scan Now") {
                        Task { await manager.refreshAll() }
                    }
                    .controlSize(.small)
                    .disabled(manager.isRefreshing)
                }
            }

            MonochromeCard {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Wireless Debugging (ADB over Wi-Fi)", systemImage: "wifi")
                        .font(.subheadline)
                        .fontWeight(.semibold)

                    Text("Pairing port and connection port are different values on Android Wireless debugging. NexLink never stores your pairing code.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("IP Address")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 110, alignment: .leading)
                            TextField("e.g. 192.168.1.42", text: $host)
                                .textFieldStyle(.roundedBorder)
                        }

                        GridRow {
                            Text("Pairing Port")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("e.g. 37099", text: $pairingPort)
                                .textFieldStyle(.roundedBorder)
                        }

                        GridRow {
                            Text("Pairing Code")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            SecureField("6-digit code", text: $pairingCode)
                                .textFieldStyle(.roundedBorder)
                        }

                        GridRow {
                            Text("Connection Port")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("e.g. 41235", text: $connectionPort)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    if let localValidationError {
                        FeedbackBanner(icon: "exclamationmark.triangle", message: localValidationError, isError: true) {
                            self.localValidationError = nil
                        }
                    } else if let managerError = manager.lastError {
                        FeedbackBanner(icon: "exclamationmark.triangle", message: managerError, isError: true) {
                            manager.clearAlerts()
                        }
                    } else if let success = manager.lastSuccessMessage {
                        FeedbackBanner(icon: "checkmark.circle", message: success, isError: false) {
                            manager.clearAlerts()
                        }
                    }

                    HStack(spacing: 10) {
                        Button("Pair Device") {
                            Task { await performPair() }
                        }
                        .disabled(manager.isPerformingAction)

                        Button("Connect") {
                            Task { await performConnect() }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(manager.isPerformingAction)

                        Spacer()

                        if manager.isPerformingAction {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func performPair() async {
        localValidationError = nil
        do {
            _ = try InputValidator.validateHost(host)
            _ = try InputValidator.validatePort(string: pairingPort)
            _ = try InputValidator.validatePairingCode(pairingCode)
        } catch {
            localValidationError = error.localizedDescription
            return
        }

        let paired = await manager.pairWirelessDevice(
            host: host,
            pairingPortString: pairingPort,
            pairingCode: pairingCode
        )
        if paired {
            // Clear sensitive pairing code from memory immediately after pairing succeeds.
            pairingCode = ""
        }
    }

    private func performConnect() async {
        localValidationError = nil
        do {
            _ = try InputValidator.validateHost(host)
            _ = try InputValidator.validatePort(string: connectionPort)
        } catch {
            localValidationError = error.localizedDescription
            return
        }

        let connected = await manager.connectWirelessDevice(
            host: host,
            connectionPortString: connectionPort
        )
        if connected {
            dismiss()
        }
    }
}
