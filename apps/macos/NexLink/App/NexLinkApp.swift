import SwiftUI
import NexLinkCore
import NexLinkFeatures

enum SidebarDestination: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case devices = "Devices"
    case mirroring = "Mirroring"
    case files = "Files"
    case connections = "Connections"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .devices: "iphone"
        case .mirroring: "rectangle.on.rectangle"
        case .files: "arrow.up.arrow.down.doc"
        case .connections: "link"
        case .settings: "gearshape"
        }
    }
}

@main
struct NexLinkApp: App {
    @State private var manager = ConnectionManager()
    @State private var selection: SidebarDestination = .overview
    @State private var showAddDeviceSheet = false

    var body: some Scene {
        WindowGroup("NexLink") {
            NavigationSplitView {
                List(SidebarDestination.allCases, selection: $selection) { item in
                    Label(item.rawValue, systemImage: item.symbol)
                        .tag(item)
                }
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
                .listStyle(.sidebar)
            } detail: {
                Group {
                    switch selection {
                    case .overview:
                        OverviewView(manager: manager) {
                            showAddDeviceSheet = true
                        }
                    case .devices:
                        DevicesView(manager: manager) {
                            showAddDeviceSheet = true
                        }
                    case .mirroring:
                        MirroringView(manager: manager)
                    case .files:
                        FilesView(manager: manager)
                    case .connections:
                        ConnectionsView(manager: manager) {
                            showAddDeviceSheet = true
                        }
                    case .settings:
                        SettingsView(manager: manager)
                    }
                }
                .frame(minWidth: 580, minHeight: 440)
            }
            .sheet(isPresented: $showAddDeviceSheet) {
                AddDeviceSheet(manager: manager)
            }
            .sheet(item: Binding(
                get: { manager.activePairingPrompt },
                set: { if $0 == nil { manager.dismissPairingPrompt() } }
            )) { prompt in
                VStack(spacing: 16) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.primary)

                    Text("Confirm NexLink Pairing")
                        .font(.title3)
                        .fontWeight(.semibold)

                    Text("Verify this 6-digit code matches **\(prompt.deviceName)**, then tap **Allow** on your Android phone:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Text(prompt.sasCode)
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .tracking(4)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                        )

                    Text("Cert SHA-256: \(prompt.serverFingerprint.prefix(24))…")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)

                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Waiting for approval on Android…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(28)
                .frame(width: 400)
            }
            .task {
                manager.start()
            }
            .onDisappear {
                manager.stop()
            }
        }
        .defaultSize(width: 920, height: 620)
    }
}
