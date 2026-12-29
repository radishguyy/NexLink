import AppKit
import Observation
import SwiftUI
import NexLinkCore
import NexLinkFeatures

/// Manages a true CleanMyMac X-style floating frosted-glass sidebar attached to the main `NSWindow`
/// as an overhanging child window (`addChildWindow(..., ordered: .above)`).
///
/// Geometry:
/// - Overhangs **26 pt outside the left edge** of the main window over the desktop.
/// - Overhangs **14 pt below the bottom edge** of the main window over the desktop.
/// - Starts **38 pt below the top edge** of the main window (cleanly beneath macOS traffic lights).
@Observable
@MainActor
final class FloatingSidebarController {
    static let sidebarWidth: CGFloat = 208
    static let leftOverhang: CGFloat = 26
    static let bottomOverhang: CGFloat = 14
    static let topInsetFromWindow: CGFloat = 38
    static let cornerRadius: CGFloat = 15

    /// Width of the main window's left region overlapped by the floating sidebar.
    static var reservedLeadingWidth: CGFloat {
        sidebarWidth - leftOverhang
    }

    private(set) var isInFullScreen: Bool = false

    private weak var mainWindow: NSWindow?
    private var sidebarPanel: FloatingSidebarPanel?
    private var hostingView: FirstMouseHostingView<AnyView>?
    private var observers: [NSObjectProtocol] = []
    private var isTemporarilyHidden: Bool = false

    private var currentSelection: SidebarDestination = .home
    private var currentDeviceName: String?
    private var currentIsStreaming: Bool = false
    private var currentAppearance: AppAppearance = .system
    private var onSelectDestination: ((SidebarDestination) -> Void)?

    func attachIfNeeded(
        to window: NSWindow,
        selection: SidebarDestination,
        activeDeviceName: String?,
        isStreaming: Bool,
        appearance: AppAppearance,
        onSelect: @escaping (SidebarDestination) -> Void
    ) {
        self.currentSelection = selection
        self.currentDeviceName = activeDeviceName
        self.currentIsStreaming = isStreaming
        self.currentAppearance = appearance
        self.onSelectDestination = onSelect

        if mainWindow !== window {
            detachObservers()
            teardownPanel()
            mainWindow = window
            isInFullScreen = window.styleMask.contains(.fullScreen)
            mountPanel(for: window)
            installObservers(for: window)
        } else {
            applyAppearance(to: sidebarPanel, appearance: appearance)
            refreshRootView()
            repositionPanel()
        }
    }

    func updateState(
        selection: SidebarDestination,
        activeDeviceName: String?,
        isStreaming: Bool,
        appearance: AppAppearance
    ) {
        currentSelection = selection
        currentDeviceName = activeDeviceName
        currentIsStreaming = isStreaming
        if currentAppearance != appearance {
            currentAppearance = appearance
            applyAppearance(to: sidebarPanel, appearance: appearance)
        }
        refreshRootView()
    }

    /// Hides or restores the floating child sidebar in lockstep with `MirrorAutoHideController`.
    func setHiddenForAutoHide(_ hidden: Bool) {
        guard isTemporarilyHidden != hidden else { return }
        isTemporarilyHidden = hidden
        guard let window = mainWindow, let panel = sidebarPanel else { return }

        if hidden {
            if panel.parent === window {
                window.removeChildWindow(panel)
            }
            panel.orderOut(nil)
        } else if !isInFullScreen && !window.isMiniaturized {
            repositionPanel()
            if panel.parent !== window {
                window.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
        }
    }

    func teardown() {
        detachObservers()
        teardownPanel()
        mainWindow = nil
    }

    // MARK: - Panel Setup & Positioning

    private func mountPanel(for window: NSWindow) {
        let frame = computeSidebarFrame(for: window)
        let panel = FloatingSidebarPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary]
        applyAppearance(to: panel, appearance: currentAppearance)

        let wrapper = NSView(frame: NSRect(origin: .zero, size: frame.size))
        wrapper.autoresizingMask = [.width, .height]
        wrapper.wantsLayer = true
        wrapper.layer?.cornerRadius = Self.cornerRadius
        wrapper.layer?.cornerCurve = .continuous
        wrapper.layer?.masksToBounds = true
        wrapper.layer?.borderWidth = 0

        let visualEffect = NSVisualEffectView(frame: wrapper.bounds.insetBy(dx: -2, dy: -2))
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.material = .underWindowBackground
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.borderWidth = 0
        wrapper.addSubview(visualEffect)

        let hosting = FirstMouseHostingView(rootView: makeSidebarRootView())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: wrapper.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor)
        ])

        panel.contentView = wrapper
        panel.invalidateShadow()

        self.hostingView = hosting
        self.sidebarPanel = panel

        if !isTemporarilyHidden && !isInFullScreen && !window.isMiniaturized {
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    private func teardownPanel() {
        if let panel = sidebarPanel {
            if let parent = panel.parent {
                parent.removeChildWindow(panel)
            }
            panel.orderOut(nil)
        }
        sidebarPanel = nil
        hostingView = nil
    }

    private func applyAppearance(to panel: NSPanel?, appearance: AppAppearance) {
        guard let panel else { return }
        switch appearance {
        case .system:
            panel.appearance = nil
        case .light:
            panel.appearance = NSAppearance(named: .aqua)
        case .dark:
            panel.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func computeSidebarFrame(for window: NSWindow) -> NSRect {
        let winFrame = window.frame
        let x = winFrame.minX - Self.leftOverhang
        let y = winFrame.minY - Self.bottomOverhang
        let height = max(260, winFrame.height - Self.topInsetFromWindow + Self.bottomOverhang)
        return NSRect(x: x, y: y, width: Self.sidebarWidth, height: height)
    }

    private func repositionPanel() {
        guard let window = mainWindow, let panel = sidebarPanel, !isTemporarilyHidden, !isInFullScreen else {
            return
        }
        let target = computeSidebarFrame(for: window)
        if abs(panel.frame.origin.x - target.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - target.origin.y) > 0.5 ||
            abs(panel.frame.size.width - target.size.width) > 0.5 ||
            abs(panel.frame.size.height - target.size.height) > 0.5 {
            panel.setFrame(target, display: true)
            panel.invalidateShadow()
        }
    }

    private func refreshRootView() {
        hostingView?.rootView = makeSidebarRootView()
    }

    private func makeSidebarRootView() -> AnyView {
        AnyView(
            FloatingSidebarContentView(
                selection: currentSelection,
                activeDeviceName: currentDeviceName,
                isStreaming: currentIsStreaming,
                onSelect: { [weak self] destination in
                    guard let self else { return }
                    self.currentSelection = destination
                    self.refreshRootView()
                    self.onSelectDestination?(destination)
                    if let window = self.mainWindow {
                        window.makeKeyAndOrderFront(nil)
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            )
            .preferredColorScheme(currentAppearance.colorScheme)
        )
    }

    // MARK: - Window Notification Observers

    private func installObservers(for window: NSWindow) {
        let nc = NotificationCenter.default

        observers.append(
            nc.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.repositionPanel()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.willMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let panel = self.sidebarPanel else { return }
                    if panel.parent === window {
                        window.removeChildWindow(panel)
                    }
                    panel.orderOut(nil)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isTemporarilyHidden, let win = self.mainWindow, let panel = self.sidebarPanel else { return }
                    self.repositionPanel()
                    if panel.parent !== win {
                        win.addChildWindow(panel, ordered: .above)
                    }
                    panel.orderFront(nil)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let panel = self.sidebarPanel else { return }
                    self.isInFullScreen = true
                    if panel.parent === window {
                        window.removeChildWindow(panel)
                    }
                    panel.orderOut(nil)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let win = self.mainWindow, let panel = self.sidebarPanel else { return }
                    self.isInFullScreen = false
                    if !self.isTemporarilyHidden {
                        self.repositionPanel()
                        if panel.parent !== win {
                            win.addChildWindow(panel, ordered: .above)
                        }
                        panel.orderFront(nil)
                    }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.teardownPanel()
                }
            }
        )
    }

    private func detachObservers() {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
    }
}

// MARK: - Custom NSPanel & First-Mouse Hosting View

private final class FloatingSidebarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

// MARK: - SwiftUI Floating Sidebar Content

struct FloatingSidebarContentView: View {
    let selection: SidebarDestination
    let activeDeviceName: String?
    let isStreaming: Bool
    let onSelect: (SidebarDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SidebarItemRow(
                title: SidebarDestination.home.rawValue,
                symbol: SidebarDestination.home.symbol,
                isSelected: selection == .home
            ) {
                onSelect(.home)
            }
            .padding(.top, 8)

            sectionLabel("Workspace")

            ForEach([SidebarDestination.mirror, .camera, .files]) { item in
                SidebarItemRow(
                    title: item.rawValue,
                    symbol: item.symbol,
                    isSelected: selection == item
                ) {
                    onSelect(item)
                }
            }

            sectionLabel("System")

            SidebarItemRow(
                title: SidebarDestination.settings.rawValue,
                symbol: SidebarDestination.settings.symbol,
                isSelected: selection == .settings
            ) {
                onSelect(.settings)
            }

            Spacer()

            Divider()
                .overlay(NotionPalette.strongBorder.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            HStack(spacing: 8) {
                LiveStatusDot(isActive: activeDeviceName != nil, isPulsing: isStreaming)
                Text(activeDeviceName ?? "No phone")
                    .font(.caption.weight(activeDeviceName != nil ? .medium : .regular))
                    .foregroundStyle(activeDeviceName != nil ? NotionPalette.ink : NotionPalette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionPalette.sidebar.opacity(0.72))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NotionPalette.muted)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }
}

private struct SidebarItemRow: View {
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
                    .foregroundStyle(isSelected ? NotionPalette.primaryFg : NotionPalette.ink.opacity(0.8))
                    .frame(width: 18)
                Text(title)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? NotionPalette.primaryFg : NotionPalette.ink.opacity(0.9))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? NotionPalette.primaryBg
                            : (isHovering ? NotionPalette.hover.opacity(0.9) : Color.clear)
                    )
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
