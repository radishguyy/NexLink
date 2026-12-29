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

    @State private var selectedPeerId: String = ""
    @State private var showOptions = false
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
        @Bindable var camera = manager.camera
        let isActive = camera.state.isActive

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Camera")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(NotionPalette.ink)
                        HStack(spacing: 6) {
                            LiveStatusDot(isActive: isActive, isPulsing: isActive)
                            Text(camera.state.displayName)
                                .font(.caption)
                                .foregroundStyle(NotionPalette.muted)
                        }
                    }
                    Spacer()
                    Button(action: onOpenPopout) {
                        Label("Pop Out", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(NotionButtonStyle(.ghost, compact: true))
                }

                if let localError {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: localError, isError: true) {
                        self.localError = nil
                    }
                } else if case .failed(let message) = camera.state {
                    FeedbackBanner(icon: "exclamationmark.triangle", message: message, isError: true)
                }

                // Hero 16:9 canvas.
                ZStack {
                    RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                        .fill(Color.black)

                    if isActive {
                        CameraPreviewCanvas(
                            broadcaster: camera.broadcaster,
                            mirrored: camera.config.mirrorHorizontally
                        )
                        .clipShape(RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius))
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "video")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(.white.opacity(0.6))
                            Text(authenticatedPeers.isEmpty
                                 ? "Pair and connect your phone from Home first"
                                 : "Ready to stream from your Android camera")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: MonochromeTheme.cardRadius)
                        .strokeBorder(NotionPalette.border, lineWidth: 1)
                )

                // Clean, focused action bar.
                HStack(spacing: 8) {
                    if isActive {
                        Button("Stop Camera") {
                            Task { await camera.stopCamera() }
                        }
                        .buttonStyle(NotionButtonStyle(.secondary))
                    } else {
                        Button("Start Camera") {
                            localError = nil
                            Task { await camera.startCamera(forPeerId: selectedPeerId) }
                        }
                        .buttonStyle(NotionButtonStyle(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(selectedPeerId.isEmpty)
                    }

                    Button {
                        camera.config.lens = camera.config.lens == .back ? .front : .back
                        if camera.config.lens == .front {
                            camera.config.torchEnabled = false
                        }
                        Task { await camera.updateLiveControls() }
                    } label: {
                        Label(camera.config.lens == .back ? "Back" : "Front", systemImage: "arrow.triangle.2.circlepath.camera")
                    }
                    .buttonStyle(NotionButtonStyle(.secondary))

                    Button {
                        camera.config.torchEnabled.toggle()
                        Task { await camera.updateLiveControls() }
                    } label: {
                        Image(systemName: camera.config.torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                    }
                    .buttonStyle(NotionButtonStyle(camera.config.torchEnabled ? .primary : .secondary))
                    .disabled(camera.config.lens == .front)
                    .help("Toggle flash / torch")

                    Button {
                        camera.config.mirrorHorizontally.toggle()
                    } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    }
                    .buttonStyle(NotionButtonStyle(camera.config.mirrorHorizontally ? .primary : .secondary))
                    .help("Mirror horizontally")

                    Spacer()
                }

                NotionDisclosure(
                    "Options & Webcam Guide",
                    subtitle: "\(camera.config.resolution.rawValue) · \(camera.config.fps.displayName)",
                    isExpanded: $showOptions
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        if authenticatedPeers.count > 1 {
                            Picker("Phone", selection: $selectedPeerId) {
                                ForEach(authenticatedPeers, id: \.id) { peer in
                                    Text(peer.name).tag(peer.id)
                                }
                            }
                            .disabled(isActive)
                        }

                        optionRow("Resolution") {
                            NotionSegmentedControl(options: CameraResolution.allCases, selection: $camera.config.resolution) {
                                $0 == .p720 ? "720p" : "1080p"
                            }
                            .disabled(isActive)
                        }
                        optionRow("Frame Rate") {
                            NotionSegmentedControl(options: CameraFPS.allCases, selection: $camera.config.fps) { $0.displayName }
                                .disabled(isActive)
                        }
                        optionRow("Bitrate") {
                            NotionSegmentedControl(options: CameraBitRate.allCases, selection: $camera.config.bitRate) { $0.displayName }
                                .disabled(isActive)
                        }

                        if let serial = firstADBSerial, let scrcpyPath = manager.mirroring.scrcpyPath {
                            Divider().overlay(NotionPalette.border)
                            Button("Open via scrcpy Camera") {
                                localError = nil
                                do {
                                    try camera.launchScrcpyCameraPreview(
                                        serial: serial,
                                        facing: camera.config.lens,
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
                        Text("For Zoom, Google Meet, or Discord on a free Apple ID: click Pop Out above, capture the 'NexLink Camera' window in OBS Studio, and start OBS Virtual Camera.")
                            .font(.caption)
                            .foregroundStyle(NotionPalette.muted)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .background(NotionPalette.canvas)
        .onAppear { syncSelection() }
        .onChange(of: authenticatedPeers.map(\.id)) { _, _ in syncSelection() }
    }

    private func optionRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NotionPalette.muted)
                .frame(width: 84, alignment: .leading)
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
