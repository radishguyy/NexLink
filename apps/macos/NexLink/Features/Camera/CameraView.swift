import AppKit
import AVFoundation
import CoreMedia
import SwiftUI
import NexLinkCore

/// Hardware-accelerated `AVSampleBufferDisplayLayer` NSView hosting decoded `CVPixelBuffer` frames.
public struct CameraPreviewCanvas: NSViewRepresentable {
    public let broadcaster: CameraFrameBroadcaster
    public let mirrored: Bool

    public init(broadcaster: CameraFrameBroadcaster, mirrored: Bool) {
        self.broadcaster = broadcaster
        self.mirrored = mirrored
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(broadcaster: broadcaster)
    }

    public func makeNSView(context: Context) -> CameraLayerHostView {
        let view = CameraLayerHostView()
        context.coordinator.attach(to: view.displayLayer)
        view.setMirrored(mirrored)
        return view
    }

    public func updateNSView(_ nsView: CameraLayerHostView, context: Context) {
        nsView.setMirrored(mirrored)
    }

    public static func dismantleNSView(_ nsView: CameraLayerHostView, coordinator: Coordinator) {
        coordinator.detach()
    }

    public final class Coordinator: @unchecked Sendable {
        private let broadcaster: CameraFrameBroadcaster
        private var sinkId: UUID?
        private weak var displayLayer: AVSampleBufferDisplayLayer?

        init(broadcaster: CameraFrameBroadcaster) {
            self.broadcaster = broadcaster
        }

        @MainActor
        func attach(to layer: AVSampleBufferDisplayLayer) {
            detach()
            displayLayer = layer
            let layerRef = WeakLayerRef(layer)
            sinkId = broadcaster.addSink { sampleBuffer in
                nonisolated(unsafe) let buffer = sampleBuffer
                DispatchQueue.main.async {
                    guard let layer = layerRef.layer else { return }
                    if layer.status == .failed {
                        layer.flush()
                    }
                    layer.sampleBufferRenderer.enqueue(buffer)
                }
            }
        }

        @MainActor
        func detach() {
            if let sinkId {
                broadcaster.removeSink(sinkId)
                self.sinkId = nil
            }
            displayLayer?.sampleBufferRenderer.flush()
            displayLayer = nil
        }
    }
}

private final class WeakLayerRef: @unchecked Sendable {
    weak var layer: AVSampleBufferDisplayLayer?
    init(_ layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }
}

public final class CameraLayerHostView: NSView {
    public let displayLayer = AVSampleBufferDisplayLayer()
    private var isMirrored = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        applyMirrorTransform()
        CATransaction.commit()
    }

    public func setMirrored(_ mirrored: Bool) {
        guard isMirrored != mirrored else { return }
        isMirrored = mirrored
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyMirrorTransform()
        CATransaction.commit()
    }

    private func applyMirrorTransform() {
        displayLayer.transform = isMirrored
            ? CATransform3DMakeScale(-1, 1, 1)
            : CATransform3DIdentity
    }
}

/// Clean pop-out window ("NexLink Camera") suitable for OBS Virtual Camera capture.
public struct CameraPopoutView: View {
    @Bindable public var manager: ConnectionManager

    public init(manager: ConnectionManager) {
        self.manager = manager
    }

    public var body: some View {
        ZStack {
            Color.black
            if manager.camera.state.isActive {
                CameraPreviewCanvas(
                    broadcaster: manager.camera.broadcaster,
                    mirrored: manager.camera.config.mirrorHorizontally
                )
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("NexLink Camera")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(minWidth: 480, minHeight: 270)
    }
}

public struct CameraView: View {
    @Bindable public var manager: ConnectionManager
    public let onOpenPopout: () -> Void
    public let onConnectPhone: (() -> Void)?

    @State private var selectedPeerId: String = ""
    @State private var showOptions = false
    @State private var localError: String?

    public init(
        manager: ConnectionManager,
        onOpenPopout: @escaping () -> Void,
        onConnectPhone: (() -> Void)? = nil
    ) {
        self.manager = manager
        self.onOpenPopout = onOpenPopout
        self.onConnectPhone = onConnectPhone
    }

    private var authenticatedPeers: [(id: String, name: String)] {
        manager.authenticatedDevices.compactMap { device in
            guard let id = device.companionDeviceId else { return nil }
            return (id, device.name)
        }
    }

    private var firstADBSerial: String? {
        manager.connectedDevices.first?.availableADBSerials.first?.serial
    }

    public var body: some View {
        @Bindable var camera = manager.camera
        let isActive = camera.state.isActive

        VStack(spacing: 0) {
            // Top utility bar
            HStack {
                if isActive {
                    HStack(spacing: 7) {
                        LiveStatusDot(isActive: true, isPulsing: true)
                        Text(camera.state.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(NotionPalette.ink)
                    }
                }
                Spacer()
                HeroPillButton("Pop Out", symbol: "arrow.up.left.and.arrow.down.right", action: onOpenPopout)
            }
            .padding(.horizontal, 26)
            .padding(.top, 16)

            if let localError {
                FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                    self.localError = nil
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
            } else if case .failed(let message) = camera.state {
                FeedbackBanner(icon: "exclamationmark.triangle", message: message, isError: true)
                    .padding(.horizontal, 28)
                    .padding(.top, 10)
            }

            if isActive {
                activeCameraStage(camera: camera)
            } else {
                idleCameraHeroStage(camera: camera)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionPalette.canvas)
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    @ViewBuilder
    private func idleCameraHeroStage(camera: CameraSessionManager) -> some View {
        @Bindable var cam = camera
        VStack(spacing: 0) {
            Spacer(minLength: 14)

            HeroGlyphBadge(
                symbol: "video",
                isConnected: !authenticatedPeers.isEmpty,
                isPulsing: false
            )
            .padding(.bottom, 16)

            Text(authenticatedPeers.first.map { "\($0.name) Camera" } ?? "Android Camera")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NotionPalette.ink)
                .padding(.bottom, 6)

            Text(
                authenticatedPeers.isEmpty
                    ? "Pair and connect your phone from Home to stream wireless H.264 video."
                    : "\(cam.config.lens == .back ? "Back" : "Front") lens · \(cam.config.resolution.rawValue) · \(cam.config.fps.displayName) over encrypted Wi-Fi."
            )
            .font(.callout)
            .foregroundStyle(NotionPalette.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            .padding(.bottom, 18)

            HStack(spacing: 8) {
                HeroPillButton(
                    cam.config.lens == .back ? "Back Lens" : "Front Lens",
                    symbol: "arrow.triangle.2.circlepath.camera"
                ) {
                    toggleLens(camera: cam)
                }

                HeroPillButton(
                    "Mirror",
                    symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    isSelected: cam.config.mirrorHorizontally
                ) {
                    cam.config.mirrorHorizontally.toggle()
                }

                HeroPillButton("Options & Guide", symbol: "slider.horizontal.3", isSelected: showOptions) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showOptions.toggle()
                    }
                }
            }

            if showOptions {
                optionsCard(camera: cam, isActive: false)
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Spacer(minLength: 16)

            if selectedPeerId.isEmpty, let onConnectPhone {
                HeroActionButton(
                    title: "Connect",
                    isActiveStop: false,
                    isDisabled: false,
                    action: onConnectPhone
                )
                .padding(.bottom, 26)
            } else {
                HeroActionButton(
                    title: "Start",
                    isActiveStop: false,
                    isDisabled: selectedPeerId.isEmpty
                ) {
                    localError = nil
                    Task { await cam.startCamera(forPeerId: selectedPeerId) }
                }
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 26)
            }
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private func activeCameraStage(camera: CameraSessionManager) -> some View {
        @Bindable var cam = camera
        VStack(spacing: 14) {
            Spacer(minLength: 4)

            CameraPreviewCanvas(
                broadcaster: cam.broadcaster,
                mirrored: cam.config.mirrorHorizontally
            )
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: MonochromeTheme.floatingRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: MonochromeTheme.floatingRadius, style: .continuous)
                    .strokeBorder(NotionPalette.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: 6)

            HStack(spacing: 8) {
                HeroPillButton(
                    cam.config.lens == .back ? "Back" : "Front",
                    symbol: "arrow.triangle.2.circlepath.camera"
                ) {
                    toggleLens(camera: cam)
                }

                HeroPillButton(
                    "Torch",
                    symbol: cam.config.torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill",
                    isSelected: cam.config.torchEnabled
                ) {
                    cam.config.torchEnabled.toggle()
                    Task { await cam.updateLiveControls() }
                }
                .disabled(cam.config.lens == .front)

                HeroPillButton(
                    "Mirror",
                    symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    isSelected: cam.config.mirrorHorizontally
                ) {
                    cam.config.mirrorHorizontally.toggle()
                }
            }

            Spacer(minLength: 4)

            HeroActionButton(
                title: "Stop",
                isActiveStop: true,
                isDisabled: false
            ) {
                Task { await cam.stopCamera() }
            }
            .padding(.bottom, 22)
        }
        .padding(.horizontal, 28)
    }

    @ViewBuilder
    private func optionsCard(camera: CameraSessionManager, isActive: Bool) -> some View {
        @Bindable var cam = camera
        MonochromeCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                if authenticatedPeers.count > 1 {
                    Picker("Phone", selection: $selectedPeerId) {
                        ForEach(authenticatedPeers, id: \.id) { peer in
                            Text(peer.name).tag(peer.id)
                        }
                    }
                    .disabled(isActive)
                }

                optionRow("Resolution") {
                    NotionSegmentedControl(options: CameraResolution.allCases, selection: $cam.config.resolution) {
                        $0 == .p720 ? "720p" : "1080p"
                    }
                    .disabled(isActive)
                }
                optionRow("Frame Rate") {
                    NotionSegmentedControl(options: CameraFPS.allCases, selection: $cam.config.fps) { $0.displayName }
                        .disabled(isActive)
                }
                optionRow("Bitrate") {
                    NotionSegmentedControl(options: CameraBitRate.allCases, selection: $cam.config.bitRate) { $0.displayName }
                        .disabled(isActive)
                }

                if let serial = firstADBSerial, let scrcpyPath = manager.mirroring.scrcpyPath {
                    Divider().overlay(NotionPalette.border)
                    Button("Open via scrcpy Camera") {
                        localError = nil
                        do {
                            try cam.launchScrcpyCameraPreview(
                                serial: serial,
                                facing: cam.config.lens,
                                scrcpyPath: scrcpyPath,
                                adbPath: manager.adbPath
                            )
                        } catch {
                            localError = error.localizedDescription
                        }
                    }
                    .buttonStyle(NotionButtonStyle(.secondary, compact: true))
                }

                Divider().overlay(NotionPalette.border)
                Text("Webcam tip: Click Pop Out above, capture 'NexLink Camera' in OBS Studio, and start OBS Virtual Camera for Zoom / Meet / Discord.")
                    .font(.caption)
                    .foregroundStyle(NotionPalette.muted)
            }
        }
        .frame(maxWidth: 480)
    }

    private func toggleLens(camera: CameraSessionManager) {
        camera.config.lens = camera.config.lens == .back ? .front : .back
        if camera.config.lens == .front {
            camera.config.torchEnabled = false
        }
        if camera.state.isActive {
            Task { await camera.updateLiveControls() }
        }
    }

    private func optionRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 80, alignment: .leading)
            control()
            Spacer()
        }
    }

    private func syncSelection() {
        if authenticatedPeers.contains(where: { $0.id == selectedPeerId }) {
            return
        }
        selectedPeerId = authenticatedPeers.first?.id ?? ""
    }
}
