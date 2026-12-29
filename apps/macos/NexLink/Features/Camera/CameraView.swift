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

/// Clean, border-minimal pop-out window ("NexLink Camera") suitable for OBS Virtual Camera capture
/// when running without a paid Apple Developer CoreMediaIO System Extension signing profile.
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
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("NexLink Camera")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Start streaming from the Camera tab in NexLink.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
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

    @State private var selectedPeerId: String = ""
    @State private var localError: String?

    public init(manager: ConnectionManager, onOpenPopout: @escaping () -> Void) {
        self.manager = manager
        self.onOpenPopout = onOpenPopout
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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if let localError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                        self.localError = nil
                    }
                } else if case .failed(let message) = manager.camera.state {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: message, isError: true)
                }

                previewCard
                controlsCard
                virtualWebcamGuideCard
            }
            .padding(24)
        }
        .navigationTitle("Camera")
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Android Camera")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("Hardware H.264 over TLS 1.3 decoded via Apple VideoToolbox. Video-only for low latency.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Clean Window", action: onOpenPopout)
                .controlSize(.small)
        }
    }

    private var previewCard: some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius)
                        .fill(Color.black)

                    if manager.camera.state.isActive {
                        CameraPreviewCanvas(
                            broadcaster: manager.camera.broadcaster,
                            mirrored: manager.camera.config.mirrorHorizontally
                        )
                        .clipShape(RoundedRectangle(cornerRadius: MonochromeTheme.controlRadius))
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "video")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(authenticatedPeers.isEmpty
                                 ? "Connect an authenticated TLS session to stream your Android camera"
                                 : "Camera idle — click Start Camera below")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)

                HStack {
                    Text(manager.camera.state.displayName)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if manager.camera.state.isActive {
                        Text("TLS 1.3 · VideoToolbox")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var controlsCard: some View {
        @Bindable var camera = manager.camera
        let isActive = camera.state.isActive

        return MonochromeCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("CAMERA CONTROLS")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)

                if authenticatedPeers.isEmpty {
                    Text("No authenticated TLS peer active. Start NexLink on Android and pair first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Target Phone", selection: $selectedPeerId) {
                        ForEach(authenticatedPeers, id: \.id) { peer in
                            Text(peer.name).tag(peer.id)
                        }
                    }
                    .disabled(isActive)
                }

                HStack(spacing: 14) {
                    Picker("Lens", selection: $camera.config.lens) {
                        ForEach(CameraLens.allCases) { lens in
                            Text(lens.displayName).tag(lens)
                        }
                    }
                    .onChange(of: camera.config.lens) { _, _ in
                        Task { await camera.updateLiveControls() }
                    }

                    Picker("Resolution", selection: $camera.config.resolution) {
                        ForEach(CameraResolution.allCases) { res in
                            Text(res.displayName).tag(res)
                        }
                    }
                    .disabled(isActive)

                    Picker("FPS", selection: $camera.config.fps) {
                        ForEach(CameraFPS.allCases) { fps in
                            Text(fps.displayName).tag(fps)
                        }
                    }
                    .disabled(isActive)

                    Picker("Bitrate", selection: $camera.config.bitRate) {
                        ForEach(CameraBitRate.allCases) { rate in
                            Text(rate.displayName).tag(rate)
                        }
                    }
                    .disabled(isActive)
                }

                HStack(spacing: 18) {
                    Toggle("Torch / Flash", isOn: $camera.config.torchEnabled)
                        .disabled(camera.config.lens == .front)
                        .onChange(of: camera.config.torchEnabled) { _, _ in
                            Task { await camera.updateLiveControls() }
                        }

                    Toggle("Mirror Horizontally", isOn: $camera.config.mirrorHorizontally)
                }
                .font(.caption)

                Divider().opacity(0.4)

                HStack(spacing: 10) {
                    if isActive {
                        Button("Stop Camera") {
                            Task { await manager.camera.stopCamera() }
                        }
                    } else {
                        Button("Start Camera") {
                            localError = nil
                            Task { await manager.camera.startCamera(forPeerId: selectedPeerId) }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(selectedPeerId.isEmpty)
                    }

                    if let serial = firstADBSerial, let scrcpyPath = manager.mirroring.scrcpyPath {
                        Button("Open via scrcpy Camera") {
                            localError = nil
                            do {
                                try manager.camera.launchScrcpyCameraPreview(
                                    serial: serial,
                                    facing: manager.camera.config.lens,
                                    scrcpyPath: scrcpyPath,
                                    adbPath: manager.adbPath
                                )
                            } catch {
                                localError = error.localizedDescription
                            }
                        }
                        .controlSize(.small)
                    }

                    Spacer()
                }
            }
        }
    }

    private var virtualWebcamGuideCard: some View {
        MonochromeCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("USING AS WEBCAM IN ZOOM / MEET / DISCORD")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Text("• macOS Sequoia requires a paid Apple Developer Program Team ID to activate a native CoreMediaIO System Extension without disabling SIP.")
                Text("• With a free Personal Apple ID, click 'Clean Window' above to open a dedicated 16:9 'NexLink Camera' window, then capture that window in OBS Studio → Start Virtual Camera to use your phone in Zoom, Google Meet, Chrome, or Discord today.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func syncSelection() {
        if authenticatedPeers.contains(where: { $0.id == selectedPeerId }) {
            return
        }
        selectedPeerId = authenticatedPeers.first?.id ?? ""
    }
}
