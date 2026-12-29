import SwiftUI
import NexLinkCore
import NexLinkFeatures

enum SidebarDestination: String, CaseIterable, Identifiable {
    case home = "Home"
    case mirror = "Mirror"
    case camera = "Camera"
    case files = "Files"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .home: "house"
        case .mirror: "rectangle.on.rectangle"
        case .camera: "video"
        case .files: "arrow.up.arrow.down.doc"
        case .settings: "slider.horizontal.3"
        }
    }
}

@main
struct NexLinkApp: App {
    @State private var manager = ConnectionManager()
    @State private var selection: SidebarDestination = .home
    @State private var showAddDeviceSheet = false
    @AppStorage("nexlink.appAppearance") private var appearanceRaw: String = AppAppearance.system.rawValue

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { AppAppearance(rawValue: appearanceRaw) ?? .system },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    var body: some Scene {
        WindowGroup("NexLink") {
            MainContentShell(
                manager: manager,
                selection: $selection,
                appearance: appearanceBinding,
                showAddDeviceSheet: $showAddDeviceSheet
            )
            .preferredColorScheme((AppAppearance(rawValue: appearanceRaw) ?? .system).colorScheme)
            .tint(NotionPalette.ink)
            .task {
                manager.start()
            }
            .onDisappear {
                manager.stop()
            }
        }
        .defaultSize(width: 900, height: 600)

        Window("NexLink Camera", id: "camera-popout") {
            CameraPopoutView(manager: manager)
        }
        .defaultSize(width: 960, height: 540)
    }
}

private struct MainContentShell: View {
    @Bindable var manager: ConnectionManager
    @Binding var selection: SidebarDestination
    @Binding var appearance: AppAppearance
    @Binding var showAddDeviceSheet: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            NotionSidebar(
                selection: $selection,
                activeDeviceName: manager.connectedDevices.first?.name,
                isStreaming: manager.camera.state.isActive || !manager.mirroring.activeSerials.isEmpty
            )

            Rectangle()
                .fill(NotionPalette.border)
                .frame(width: 1)

            ZStack {
                NotionPalette.canvas.ignoresSafeArea()
                Group {
                    switch selection {
                    case .home:
                        OverviewView(
                            manager: manager,
                            onAddDevice: { showAddDeviceSheet = true },
                            onNavigateCamera: {
                                withAnimation(.easeInOut(duration: 0.16)) { selection = .camera }
                            },
                            onNavigateFiles: {
                                withAnimation(.easeInOut(duration: 0.16)) { selection = .files }
                            }
                        )
                    case .mirror:
                        MirroringView(manager: manager)
                    case .camera:
                        CameraView(manager: manager) {
                            openWindow(id: "camera-popout")
                        }
                    case .files:
                        FilesView(manager: manager)
                    case .settings:
                        SettingsView(manager: manager, appearance: $appearance) {
                            showAddDeviceSheet = true
                        }
                    }
                }
                .id(selection)
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.15), value: selection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 740, minHeight: 500)
        .sheet(isPresented: $showAddDeviceSheet) {
            AddDeviceSheet(manager: manager)
        }
        .sheet(item: Binding(
            get: { manager.activePairingPrompt },
            set: { if $0 == nil { manager.dismissPairingPrompt() } }
        )) { prompt in
            VStack(spacing: 18) {
                Image(systemName: "lock")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(NotionPalette.ink)

                Text("Confirm Pairing")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(NotionPalette.ink)

                Text("Check that this code matches **\(prompt.deviceName)**, then tap **Allow** on your phone.")
                    .font(.callout)
                    .foregroundStyle(NotionPalette.muted)
                    .multilineTextAlignment(.center)

                Text(prompt.sasCode)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .tracking(5)
                    .foregroundStyle(NotionPalette.ink)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                            .fill(NotionPalette.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                            .strokeBorder(NotionPalette.strongBorder, lineWidth: 1)
                    )

                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for approval…")
                        .font(.caption)
                        .foregroundStyle(NotionPalette.muted)
                }
            }
            .padding(28)
            .frame(width: 380)
            .background(NotionPalette.canvas)
        }
    }
}

private struct NotionSidebar: View {
    @Binding var selection: SidebarDestination
    let activeDeviceName: String?
    let isStreaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(NotionPalette.primaryFg)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(NotionPalette.primaryBg)
                    )
                Text("NexLink")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(NotionPalette.ink)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 16)

            ForEach(SidebarDestination.allCases) { item in
                SidebarRowButton(
                    title: item.rawValue,
                    symbol: item.symbol,
                    isSelected: selection == item
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = item
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                LiveStatusDot(isActive: activeDeviceName != nil, isPulsing: isStreaming)
                Text(activeDeviceName ?? "No device")
                    .font(.caption)
                    .foregroundStyle(activeDeviceName != nil ? NotionPalette.ink : NotionPalette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .padding(.horizontal, 10)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(NotionPalette.sidebar)
    }
}

private struct SidebarRowButton: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? NotionPalette.ink : NotionPalette.muted)
                    .frame(width: 18)
                Text(title)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? NotionPalette.ink : NotionPalette.muted)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                    .fill(isSelected ? NotionPalette.activeRow : (isHovering ? NotionPalette.hover : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeInOut(duration: 0.15), value: isSelected)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
