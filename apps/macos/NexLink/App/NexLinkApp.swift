import SwiftUI
import NexLinkCore
import NexLinkFeatures

enum SidebarDestination: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case devices = "Devices"
    case mirroring = "Mirroring"
    case connections = "Connections"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .devices: "iphone"
        case .mirroring: "rectangle.on.rectangle"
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
                    case .connections:
                        ConnectionsView(manager: manager) {
                            showAddDeviceSheet = true
                        }
                    case .settings:
                        SettingsView(manager: manager)
                    }
                }
                .frame(minWidth: 560, minHeight: 440)
            }
            .sheet(isPresented: $showAddDeviceSheet) {
                AddDeviceSheet(manager: manager)
            }
            .task {
                manager.start()
            }
            .onDisappear {
                manager.stop()
            }
        }
        .defaultSize(width: 900, height: 600)
    }
}
