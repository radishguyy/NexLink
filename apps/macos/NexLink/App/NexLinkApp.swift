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
        case .files: "arrow.up.doc"
        case .settings: "slider.horizontal.3"
        }
    }
}

@main
struct NexLinkApp: App {
    @State private var manager = ConnectionManager()
    @State private var autoHideController = MirrorAutoHideController()
    @State private var sidebarController = FloatingSidebarController()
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
                sidebarController: sidebarController,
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
                sidebarController.teardown()
                autoHideController.teardown()
                manager.stop()
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 600)

        Window("NexLink Camera", id: "camera-popout") {
            CameraPopoutView(manager: manager)
        }
        .defaultSize(width: 960, height: 540)
    }
}

private struct MainContentShell: View {
    @Bindable var manager: ConnectionManager
    @Bindable var autoHideController: MirrorAutoHideController
    @Bindable var sidebarController: FloatingSidebarController
    @Binding var selection: SidebarDestination
    @Binding var appearance: AppAppearance
    @Binding var autoHideWhileMirroring: Bool
    @Binding var showAddDeviceSheet: Bool
    @Environment(\.openWindow) private var openWindow

    private var activeDeviceName: String? {
        manager.connectedDevices.first?.name
    }

    private var isStreamingAny: Bool {
        manager.camera.state.isActive || !manager.mirroring.activeSerials.isEmpty
    }

    private var activeMirroringDeviceName: String? {
        guard let firstSerial = manager.mirroring.activeSerials.first else {
            return activeDeviceName
        }
        return manager.connectedDevices.first(where: { device in
            device.availableADBSerials.contains(where: { $0.serial == firstSerial })
        })?.name ?? activeDeviceName
    }

    var body: some View {
        ZStack {
            NotionPalette.canvas.ignoresSafeArea()

            MainWindowAccessor { window in
                autoHideController.registerMainWindow(window)
                sidebarController.attachIfNeeded(
                    to: window,
                    selection: selection,
                    activeDeviceName: activeDeviceName,
                    isStreaming: isStreamingAny,
                    appearance: appearance
                ) { destination in
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selection = destination
                    }
                }
            }
            .frame(width: 0, height: 0)

            HStack(spacing: 0) {
                if sidebarController.isInFullScreen {
                    // Fullscreen fallback where overhanging child windows don't protrude off-screen
                    FloatingSidebarContentView(
                        selection: selection,
                        activeDeviceName: activeDeviceName,
                        isStreaming: isStreamingAny
                    ) { destination in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selection = destination
                        }
                    }
                    .frame(width: 204)
                } else {
                    // Reserve the exact interior overlap of the overhanging child-window sidebar
                    Color.clear
                        .frame(width: FloatingSidebarController.reservedLeadingWidth)
                }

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
                                },
                                onConnectPhone: {
                                    showAddDeviceSheet = true
                                }
                            )
                        case .camera:
                            CameraView(
                                manager: manager,
                                onOpenPopout: { openWindow(id: "camera-popout") },
                                onConnectPhone: {
                                    withAnimation(.easeInOut(duration: 0.16)) { selection = .home }
                                }
                            )
                        case .files:
                            FilesView(
                                manager: manager,
                                onConnectPhone: {
                                    withAnimation(.easeInOut(duration: 0.16)) { selection = .home }
                                }
                            )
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
        .frame(minWidth: 760, minHeight: 520)
        .onAppear {
            configureAutoHideCallbacks()
            syncAutoHideState()
            syncFloatingSidebar()
        }
        .onChange(of: selection) { _, _ in
            syncFloatingSidebar()
        }
        .onChange(of: activeDeviceName) { _, _ in
            syncFloatingSidebar()
        }
        .onChange(of: isStreamingAny) { _, _ in
            syncFloatingSidebar()
        }
        .onChange(of: manager.mirroring.activeSerials) { _, _ in
            syncAutoHideState()
            syncFloatingSidebar()
        }
        .onChange(of: autoHideWhileMirroring) { _, _ in
            syncAutoHideState()
        }
        .onChange(of: appearance) { _, _ in
            syncAutoHideState()
            syncFloatingSidebar()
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

    private func syncFloatingSidebar() {
        sidebarController.updateState(
            selection: selection,
            activeDeviceName: activeDeviceName,
            isStreaming: isStreamingAny,
            appearance: appearance
        )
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
            },
            onWindowAutoHideChanged: { hidden in
                sidebarController.setHiddenForAutoHide(hidden)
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
