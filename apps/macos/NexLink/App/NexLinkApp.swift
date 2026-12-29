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
        case .home: "sparkles"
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
    @State private var autoHideController = MirrorAutoHideController()
    @State private var selection: SidebarDestination = .home
    @State private var showAddDeviceSheet = false

    @AppStorage(NexLinkPreferences.appAppearanceKey)
    private var appearanceRaw: String = AppAppearance.system.rawValue

    @AppStorage(NexLinkPreferences.autoHideWhileMirroringKey)
    private var autoHideWhileMirroring: Bool = true

    private var currentAppearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { currentAppearance },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    var body: some Scene {
        WindowGroup("NexLink") {
            MainContentShell(
                manager: manager,
                autoHideController: autoHideController,
                selection: $selection,
                appearance: appearanceBinding,
                autoHideWhileMirroring: $autoHideWhileMirroring,
                showAddDeviceSheet: $showAddDeviceSheet
            )
            .preferredColorScheme(currentAppearance.colorScheme)
            .tint(NotionPalette.ink)
            .task {
                manager.start()
            }
            .onDisappear {
                autoHideController.teardown()
                manager.stop()
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 620)

        Window("NexLink Camera", id: "camera-popout") {
            CameraPopoutView(manager: manager)
        }
        .defaultSize(width: 960, height: 540)
    }
}

private struct MainContentShell: View {
    @Bindable var manager: ConnectionManager
    @Bindable var autoHideController: MirrorAutoHideController
    @Binding var selection: SidebarDestination
    @Binding var appearance: AppAppearance
    @Binding var autoHideWhileMirroring: Bool
    @Binding var showAddDeviceSheet: Bool
    @Environment(\.openWindow) private var openWindow

    private var activeMirroringDeviceName: String? {
        guard let firstSerial = manager.mirroring.activeSerials.first else {
            return manager.connectedDevices.first?.name
        }
        return manager.connectedDevices.first(where: { device in
            device.availableADBSerials.contains(where: { $0.serial == firstSerial })
        })?.name ?? manager.connectedDevices.first?.name
    }

    var body: some View {
        ZStack {
            // Unified borderless backdrop running edge-to-edge under macOS traffic lights
            NotionPalette.canvas.ignoresSafeArea()

            MainWindowAccessor { window in
                autoHideController.registerMainWindow(window)
            }
            .frame(width: 0, height: 0)

            HStack(spacing: 0) {
                FloatingSidebar(
                    selection: $selection,
                    activeDeviceName: manager.connectedDevices.first?.name,
                    isStreaming: manager.camera.state.isActive || !manager.mirroring.activeSerials.isEmpty
                )
                // Inset below macOS traffic lights on the top-left, echoing CleanMyMac X
                .padding(.top, 36)
                .padding(.leading, 14)
                .padding(.bottom, 14)

                ZStack {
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
                            MirroringView(
                                manager: manager,
                                onHideToTopBar: {
                                    autoHideController.hideToTopEdgeNow()
                                }
                            )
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
                .animation(.easeInOut(duration: 0.16), value: selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 780, minHeight: 540)
        .onAppear {
            configureAutoHideCallbacks()
            syncAutoHideState()
        }
        .onChange(of: manager.mirroring.activeSerials) { _, _ in
            syncAutoHideState()
        }
        .onChange(of: autoHideWhileMirroring) { _, _ in
            syncAutoHideState()
        }
        .onChange(of: appearance) { _, _ in
            syncAutoHideState()
        }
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

    private func configureAutoHideCallbacks() {
        autoHideController.configureCallbacks(
            onShowMainWindow: {},
            onOpenCamera: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    selection = .camera
                }
            },
            onOpenFiles: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    selection = .files
                }
            },
            onStopMirroring: {
                manager.mirroring.stopAll()
            }
        )
    }

    private func syncAutoHideState() {
        autoHideController.sync(
            isMirroringActive: !manager.mirroring.activeSerials.isEmpty,
            deviceName: activeMirroringDeviceName,
            autoHideEnabled: autoHideWhileMirroring,
            appearance: appearance
        )
    }
}

/// CleanMyMac X-inspired floating frosted translucent sidebar card.
private struct FloatingSidebar: View {
    @Binding var selection: SidebarDestination
    let activeDeviceName: String?
    let isStreaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Hero primary nav row (CleanMyMac "Smart Scan" equivalent)
            SidebarRowButton(
                title: SidebarDestination.home.rawValue,
                symbol: SidebarDestination.home.symbol,
                isSelected: selection == .home
            ) {
                select(.home)
            }
            .padding(.top, 6)

            sidebarSectionLabel("Workspace")

            ForEach([SidebarDestination.mirror, .camera, .files]) { item in
                SidebarRowButton(
                    title: item.rawValue,
                    symbol: item.symbol,
                    isSelected: selection == item
                ) {
                    select(item)
                }
            }

            sidebarSectionLabel("System")

            SidebarRowButton(
                title: SidebarDestination.settings.rawValue,
                symbol: SidebarDestination.settings.symbol,
                isSelected: selection == .settings
            ) {
                select(.settings)
            }

            Spacer()

            Divider()
                .overlay(NotionPalette.border)
                .padding(.horizontal, 6)
                .padding(.bottom, 4)

            HStack(spacing: 8) {
                LiveStatusDot(isActive: activeDeviceName != nil, isPulsing: isStreaming)
                Text(activeDeviceName ?? "No phone")
                    .font(.caption.weight(activeDeviceName != nil ? .medium : .regular))
                    .foregroundStyle(activeDeviceName != nil ? NotionPalette.ink : NotionPalette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                VibrancyView(material: .sidebar, blendingMode: .behindWindow)
                NotionPalette.sidebar.opacity(0.76)
            }
            .clipShape(RoundedRectangle(cornerRadius: MonochromeTheme.floatingRadius, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MonochromeTheme.floatingRadius, style: .continuous)
                .strokeBorder(NotionPalette.border, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 6)
    }

    private func sidebarSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NotionPalette.subtle)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func select(_ item: SidebarDestination) {
        withAnimation(.easeInOut(duration: 0.15)) {
            selection = item
        }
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
                RoundedRectangle(cornerRadius: 8, style: .continuous)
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
