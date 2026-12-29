import AppKit
import Observation
import SwiftUI
import NexLinkCore
import NexLinkFeatures

/// Coordinates auto-hiding the main NexLink window while phone mirroring is active
/// and revealing a sleek frosted floating control pill when the cursor hovers at the top center of the screen.
/// Uses standard AppKit mouse coordinates and `NSTrackingArea` — zero Accessibility permissions required.
@Observable
@MainActor
final class MirrorAutoHideController {
    private(set) var isWindowAutoHidden: Bool = false
    private(set) var isHoverBarExpanded: Bool = false

    private weak var mainWindow: NSWindow?
    private var hoverPanel: NSPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var expandTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var initialPeekTask: Task<Void, Never>?

    private var wasMirroringActive: Bool = false
    private var manuallyRevealedDuringSession: Bool = false

    private var currentDeviceName: String = "Android Phone"
    private var currentAppearance: AppAppearance = .system
    private var onShowMainWindow: (() -> Void)?
    private var onOpenCamera: (() -> Void)?
    private var onOpenFiles: (() -> Void)?
    private var onStopMirroring: (() -> Void)?
    private var onWindowAutoHideChanged: ((Bool) -> Void)?

    private static let expandedSize = NSSize(width: 476, height: 54)
    private static let collapsedSize = NSSize(width: 116, height: 5)

    func configureCallbacks(
        onShowMainWindow: @escaping () -> Void,
        onOpenCamera: @escaping () -> Void,
        onOpenFiles: @escaping () -> Void,
        onStopMirroring: @escaping () -> Void,
        onWindowAutoHideChanged: ((Bool) -> Void)? = nil
    ) {
        self.onShowMainWindow = onShowMainWindow
        self.onOpenCamera = onOpenCamera
        self.onOpenFiles = onOpenFiles
        self.onStopMirroring = onStopMirroring
        self.onWindowAutoHideChanged = onWindowAutoHideChanged
    }

    func registerMainWindow(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
    }

    /// Synchronizes auto-hide window state whenever mirroring sessions or preferences change.
    func sync(
        isMirroringActive: Bool,
        deviceName: String?,
        autoHideEnabled: Bool,
        appearance: AppAppearance
    ) {
        if let deviceName, !deviceName.isEmpty {
            currentDeviceName = deviceName
        }
        if currentAppearance != appearance {
            currentAppearance = appearance
            refreshPanelContent()
        } else {
            refreshPanelContent()
        }

        let justStarted = !wasMirroringActive && isMirroringActive
        let justStopped = wasMirroringActive && !isMirroringActive
        wasMirroringActive = isMirroringActive

        if justStopped || !isMirroringActive {
            manuallyRevealedDuringSession = false
            disengageAutoHide(restoreMainWindow: isWindowAutoHidden)
            return
        }

        if !autoHideEnabled {
            if isWindowAutoHidden {
                disengageAutoHide(restoreMainWindow: true)
            }
            return
        }

        if justStarted {
            manuallyRevealedDuringSession = false
            engageAutoHide(withInitialPeek: true)
        } else if !isWindowAutoHidden && !manuallyRevealedDuringSession {
            engageAutoHide(withInitialPeek: true)
        }
    }

    /// Explicitly hides the main window into the top-edge hover bar during an active mirroring session.
    func hideToTopEdgeNow() {
        manuallyRevealedDuringSession = false
        engageAutoHide(withInitialPeek: true)
    }

    /// Restores the main NexLink window while keeping the mirroring session running.
    func revealMainWindow(andNavigate action: (() -> Void)? = nil) {
        manuallyRevealedDuringSession = true
        disengageAutoHide(restoreMainWindow: true)
        action?()
    }

    func teardown() {
        cancelTimers()
        removeMouseMonitors()
        hoverPanel?.orderOut(nil)
        hoverPanel = nil
        isWindowAutoHidden = false
        isHoverBarExpanded = false
    }

    // MARK: - Private Lifecycle

    private func engageAutoHide(withInitialPeek: Bool) {
        isWindowAutoHidden = true
        onWindowAutoHideChanged?(true)
        ensureHoverPanelMounted()
        installMouseMonitorsIfNeeded()

        if let window = mainWindow, window.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                window.animator().alphaValue = 0.0
            } completionHandler: {
                Task { @MainActor [weak window] in
                    window?.orderOut(nil)
                    window?.alphaValue = 1.0
                }
            }
        }

        if withInitialPeek {
            setExpanded(true)
            initialPeekTask?.cancel()
            initialPeekTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self else { return }
                if !self.isCursorInsideActiveZone() {
                    self.setExpanded(false)
                }
            }
        }
    }

    private func disengageAutoHide(restoreMainWindow: Bool) {
        cancelTimers()
        removeMouseMonitors()
        isHoverBarExpanded = false
        hoverPanel?.orderOut(nil)
        hoverPanel = nil

        let shouldRestore = restoreMainWindow || isWindowAutoHidden
        isWindowAutoHidden = false

        if shouldRestore, let window = mainWindow {
            window.alphaValue = 1.0
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        onWindowAutoHideChanged?(false)
    }

    private func ensureHoverPanelMounted() {
        let screen = targetScreen()
        let frame = panelFrame(expanded: isHoverBarExpanded, on: screen)

        if let existing = hoverPanel {
            refreshPanelContent()
            existing.setFrame(frame, display: true)
            existing.orderFrontRegardless()
            return
        }

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let trackingContainer = HoverTrackingContainerView(
            onMouseEntered: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleExpand()
                }
            },
            onMouseExited: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleCollapseIfNeeded()
                }
            }
        )

        let hosting = NSHostingView(rootView: makeHoverBarRootView())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        trackingContainer.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: trackingContainer.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trackingContainer.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: trackingContainer.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: trackingContainer.bottomAnchor)
        ])

        panel.contentView = trackingContainer
        panel.orderFrontRegardless()
        hoverPanel = panel
    }

    private func refreshPanelContent() {
        guard let container = hoverPanel?.contentView,
              let hosting = container.subviews.first as? NSHostingView<AnyView> else {
            return
        }
        hosting.rootView = makeHoverBarRootView()
    }

    private func makeHoverBarRootView() -> AnyView {
        AnyView(
            MirrorTopHoverBarView(
                deviceName: currentDeviceName,
                isExpanded: isHoverBarExpanded,
                onHoverTopStrip: { [weak self] in
                    self?.scheduleExpand()
                },
                onShowWindow: { [weak self] in
                    self?.revealMainWindow { [weak self] in
                        self?.onShowMainWindow?()
                    }
                },
                onOpenCamera: { [weak self] in
                    self?.revealMainWindow { [weak self] in
                        self?.onOpenCamera?()
                    }
                },
                onOpenFiles: { [weak self] in
                    self?.revealMainWindow { [weak self] in
                        self?.onOpenFiles?()
                    }
                },
                onStopMirror: { [weak self] in
                    self?.onStopMirroring?()
                }
            )
            .preferredColorScheme(currentAppearance.colorScheme)
        )
    }

    // MARK: - Top-Edge Mouse Monitoring

    private func installMouseMonitorsIfNeeded() {
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluateMouseLocation()
                }
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.evaluateMouseLocation()
                }
                return event
            }
        }
    }

    private func removeMouseMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func evaluateMouseLocation() {
        guard isWindowAutoHidden else { return }
        if isHoverBarExpanded {
            if isCursorInsideActiveZone() {
                collapseTask?.cancel()
                collapseTask = nil
            } else {
                scheduleCollapseIfNeeded()
            }
        } else if isCursorAtTopTriggerEdge() {
            scheduleExpand()
        } else {
            expandTask?.cancel()
            expandTask = nil
        }
    }

    private func isCursorAtTopTriggerEdge() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = screenContaining(point: mouse) ?? targetScreen() else { return false }
        let halfTriggerWidth = min(260.0, screen.frame.width * 0.30)
        let withinCenterX = abs(mouse.x - screen.frame.midX) <= halfTriggerWidth
        let nearTopEdge = mouse.y >= (screen.visibleFrame.maxY - 6.0)
        return withinCenterX && nearTopEdge
    }

    private func isCursorInsideActiveZone() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = screenContaining(point: mouse) ?? targetScreen() else { return false }
        let frame = panelFrame(expanded: true, on: screen)
        let padded = frame.insetBy(dx: -28, dy: -22)
        let alsoInMenuBarAbove = abs(mouse.x - frame.midX) <= (frame.width / 2 + 28) && mouse.y >= frame.minY
        return padded.contains(mouse) || alsoInMenuBarAbove
    }

    private func scheduleExpand() {
        guard isWindowAutoHidden, !isHoverBarExpanded else { return }
        collapseTask?.cancel()
        collapseTask = nil
        guard expandTask == nil else { return }

        expandTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 110_000_000)
            guard !Task.isCancelled, let self, self.isWindowAutoHidden else { return }
            self.expandTask = nil
            self.setExpanded(true)
        }
    }

    private func scheduleCollapseIfNeeded() {
        guard isWindowAutoHidden, isHoverBarExpanded else { return }
        expandTask?.cancel()
        expandTask = nil
        guard collapseTask == nil else { return }

        collapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 340_000_000)
            guard !Task.isCancelled, let self, self.isWindowAutoHidden else { return }
            self.collapseTask = nil
            if !self.isCursorInsideActiveZone() {
                self.setExpanded(false)
            }
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard isHoverBarExpanded != expanded else { return }
        isHoverBarExpanded = expanded
        guard let panel = hoverPanel else { return }
        let screen = screenContaining(point: NSEvent.mouseLocation) ?? targetScreen()
        let targetFrame = panelFrame(expanded: expanded, on: screen)
        panel.setFrame(targetFrame, display: true)
        refreshPanelContent()
        panel.orderFrontRegardless()
    }

    private func cancelTimers() {
        expandTask?.cancel()
        expandTask = nil
        collapseTask?.cancel()
        collapseTask = nil
        initialPeekTask?.cancel()
        initialPeekTask = nil
    }

    private func targetScreen() -> NSScreen? {
        mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    private func panelFrame(expanded: Bool, on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        let full = screen?.frame ?? visible
        let size = expanded ? Self.expandedSize : Self.collapsedSize
        let x = round(full.midX - size.width / 2.0)
        let y = expanded
            ? round(visible.maxY - size.height - 6.0)
            : round(visible.maxY - size.height)
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }
}

// MARK: - AppKit Tracking View & Window Accessor

private final class HoverTrackingContainerView: NSView {
    private let onMouseEntered: () -> Void
    private let onMouseExited: () -> Void
    private var trackingAreaRef: NSTrackingArea?

    init(onMouseEntered: @escaping () -> Void, onMouseExited: @escaping () -> Void) {
        self.onMouseEntered = onMouseEntered
        self.onMouseExited = onMouseExited
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited()
    }
}

/// Captures the hosting `NSWindow` of `MainContentShell` so it can be cleanly hidden/restored and dragged by background.
struct MainWindowAccessor: NSViewRepresentable {
    let onWindowResolved: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowObservingView()
        view.onWindowChanged = onWindowResolved
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            onWindowResolved(window)
        }
    }

    private final class WindowObservingView: NSView {
        var onWindowChanged: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowChanged?(window)
            }
        }
    }
}

// MARK: - SwiftUI Floating Top-Edge Hover Pill

private struct MirrorTopHoverBarView: View {
    let deviceName: String
    let isExpanded: Bool
    let onHoverTopStrip: () -> Void
    let onShowWindow: () -> Void
    let onOpenCamera: () -> Void
    let onOpenFiles: () -> Void
    let onStopMirror: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            if isExpanded {
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        LiveStatusDot(isActive: true, isPulsing: true)
                        Text(deviceName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NotionPalette.ink)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)

                    Spacer(minLength: 6)

                    HeroPillButton("NexLink", symbol: "macwindow", action: onShowWindow)
                    HeroPillButton("Camera", symbol: "video", action: onOpenCamera)
                    HeroPillButton("Files", symbol: "arrow.up.doc", action: onOpenFiles)

                    Button(action: onStopMirror) {
                        Text("Stop")
                    }
                    .buttonStyle(NotionButtonStyle(.primary, compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    ZStack {
                        VibrancyView(material: .popover, blendingMode: .behindWindow)
                        NotionPalette.canvas.opacity(0.82)
                    }
                    .clipShape(Capsule())
                )
                .overlay(
                    Capsule()
                        .strokeBorder(NotionPalette.strongBorder, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)
                .padding(.horizontal, 6)
                .padding(.top, 2)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                // Subtle 4pt top-edge indicator pill so the user knows where to hover
                Capsule()
                    .fill(NotionPalette.ink.opacity(0.24))
                    .frame(width: 64, height: 3)
                    .padding(.top, 1)
                    .onHover { hovering in
                        if hovering {
                            onHoverTopStrip()
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isExpanded)
    }
}
