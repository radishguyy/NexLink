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
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(NotionPalette.ink)
                    Text("Plug in via USB or connect over Wireless debugging.")
                        .font(.callout)
                        .foregroundStyle(NotionPalette.muted)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(NotionButtonStyle(.ghost, compact: true))
            }

            MonochromeCard {
                HStack(spacing: 12) {
                    Image(systemName: "cable.connector")
                        .foregroundStyle(NotionPalette.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("USB")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(NotionPalette.ink)
                        Text("Enable USB debugging and plug in — detected automatically.")
                            .font(.caption)
                            .foregroundStyle(NotionPalette.muted)
                    }
                    Spacer()
                    Button("Scan") {
                        Task { await manager.refreshAll() }
                    }
                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                    .disabled(manager.isRefreshing)
                }
            }

            MonochromeCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Wireless ADB")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(NotionPalette.ink)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("IP Address")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                                .frame(width: 100, alignment: .leading)
                            TextField("192.168.1.12", text: $host)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Pairing Port")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                            TextField("37099", text: $pairingPort)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Pairing Code")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                            SecureField("6-digit code", text: $pairingCode)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Connect Port")
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                            TextField("41313", text: $connectionPort)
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
                        FeedbackBanner(icon: "checkmark", message: success, isError: false) {
                            manager.clearAlerts()
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Pair") {
                            Task { await performPair() }
                        }
                        .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                        .disabled(manager.isPerformingAction)

                        Button("Connect") {
                            Task { await performConnect() }
                        }
                        .buttonStyle(NotionButtonStyle(.primary, compact: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(manager.isPerformingAction)

                        Spacer()

                        if manager.isPerformingAction {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(NotionPalette.canvas)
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
